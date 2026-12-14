// The app's main process: the window, the bot token, scans, and the results worker.
import { app, BrowserWindow, dialog, ipcMain, safeStorage, shell } from 'electron';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { Worker } from 'node:worker_threads';
import { ArchiveStore } from '../core/store';
import { DiscordClient } from '../core/discord';
import type { ScanProgress } from '../core/scanner';

// Lets tests point the app at a scratch folder.
if (process.env.RECAP_USER_DATA) app.setPath('userData', process.env.RECAP_USER_DATA);

const archivesDir = () => path.join(app.getPath('userData'), 'Archives');
let store: ArchiveStore;
let window: BrowserWindow | null = null;

// MARK: Bot token, kept encrypted with Windows' own data protection (DPAPI), like the Mac app's Keychain.

const tokenFile = () => path.join(app.getPath('userData'), 'bot-token.bin');

function loadToken(): string {
  try {
    const data = fs.readFileSync(tokenFile());
    return safeStorage.isEncryptionAvailable() ? safeStorage.decryptString(data) : data.toString('utf8');
  } catch {
    return '';
  }
}

function saveToken(token: string) {
  fs.mkdirSync(app.getPath('userData'), { recursive: true });
  const data = safeStorage.isEncryptionAvailable() ? safeStorage.encryptString(token) : Buffer.from(token, 'utf8');
  fs.writeFileSync(tokenFile(), data);
}

// MARK: Results worker

let resultsWorker: Worker;
let nextRequest = 1;
const pending = new Map<number, { resolve: (v: unknown) => void; reject: (e: Error) => void }>();

function startResultsWorker() {
  resultsWorker = new Worker(path.join(__dirname, 'resultsWorker.js'), { workerData: { directory: archivesDir() } });
  resultsWorker.on('message', ({ id, result, error }) => {
    const p = pending.get(id);
    if (!p) return;
    pending.delete(id);
    if (error) p.reject(new Error(error)); else p.resolve(result);
  });
  resultsWorker.on('error', (error: Error) => {
    for (const p of pending.values()) p.reject(error);
    pending.clear();
    startResultsWorker();
  });
}

function ask(type: string, guildID: string, value?: unknown): Promise<any> {
  return new Promise((resolve, reject) => {
    const id = nextRequest++;
    pending.set(id, { resolve, reject });
    resultsWorker.postMessage({ id, type, guildID, value });
  });
}

// MARK: Scanning

let scanWorker: Worker | null = null;
let scanningGuildID: string | null = null;

function send(channel: string, payload?: unknown) {
  window?.webContents.send(channel, payload);
}

/** Calendar year 2026 in this computer's time zone, like the Mac app. */
const rangeStart = () => new Date(2026, 0, 1).getTime();
const rangeEnd = () => new Date(2027, 0, 1).getTime();

function startScan(token: string, guildID: string, guildName: string, includeReactors: boolean) {
  if (scanWorker) return;
  scanningGuildID = guildID;
  scanWorker = new Worker(path.join(__dirname, 'scanWorker.js'), {
    workerData: { token, guildID, guildName, includeReactors, directory: archivesDir(), rangeStart: rangeStart(), rangeEnd: rangeEnd() },
  });
  send('scan:status', { guildID, phase: 'finding' });
  scanWorker.on('message', async (m: { type: string; progress?: ScanProgress; error?: string | null }) => {
    if (m.type === 'progress') send('scan:status', { guildID, phase: 'scanning', progress: m.progress });
    if (m.type === 'saving') send('scan:status', { guildID, phase: 'saving' });
    if (m.type === 'done') {
      await scanWorker?.terminate();
      scanWorker = null;
      scanningGuildID = null;
      send('scan:status', { guildID, phase: 'idle', error: m.error ?? null });
      send('servers:changed');
    }
  });
  scanWorker.on('error', (error: Error) => {
    scanWorker = null;
    scanningGuildID = null;
    send('scan:status', { guildID, phase: 'idle', error: error.message });
  });
}

// MARK: IPC

function registerIPC() {
  ipcMain.handle('token:get', () => loadToken());

  ipcMain.handle('connect', async (_e, token: string) => {
    const trimmed = token.trim();
    const guilds = await new DiscordClient(trimmed).guilds();
    saveToken(trimmed);
    return guilds.map((g) => ({ id: g.id, name: g.name }));
  });

  ipcMain.handle('servers:list', () => store.savedServers());
  ipcMain.handle('scan:start', (_e, a: { token: string; guildID: string; guildName: string; includeReactors: boolean }) =>
    startScan(a.token.trim(), a.guildID, a.guildName, a.includeReactors));
  ipcMain.handle('scan:cancel', () => scanWorker?.postMessage('cancel'));
  ipcMain.handle('scan:current', () => scanningGuildID);

  ipcMain.handle('scan:startOver', async (_e, guildID: string) => {
    const choice = await dialog.showMessageBox(window!, {
      type: 'warning', buttons: ['Start Over', 'Cancel'], defaultId: 1, cancelId: 1,
      message: 'Delete this server’s saved scan?',
      detail: 'Every saved message is removed and the next scan starts from scratch. Your award settings and omitted people stay.',
    });
    if (choice.response !== 0) return false;
    store.deleteArchive(guildID);
    await ask('forget', guildID);
    send('servers:changed');
    return true;
  });

  ipcMain.handle('results', (_e, type: string, guildID: string, value?: unknown) => ask(type, guildID, value));

  ipcMain.handle('export:csv', async (_e, guildID: string, serverName: string) => {
    const result = await dialog.showSaveDialog(window!, {
      defaultPath: `${safeName(serverName)} 2026 Leaderboards.csv`, filters: [{ name: 'CSV', extensions: ['csv'] }],
    });
    if (result.canceled || !result.filePath) return;
    fs.writeFileSync(result.filePath, '﻿' + (await ask('csv', guildID)), 'utf8');
  });

  ipcMain.handle('export:json', async (_e, guildID: string, serverName: string) => {
    const result = await dialog.showSaveDialog(window!, {
      defaultPath: `${safeName(serverName)} 2026 Raw Data.json`, filters: [{ name: 'JSON', extensions: ['json'] }],
    });
    if (result.canceled || !result.filePath) return;
    fs.copyFileSync(store.archivePath(guildID), result.filePath);
  });

  ipcMain.handle('openArchives', () => {
    fs.mkdirSync(archivesDir(), { recursive: true });
    return shell.openPath(archivesDir());
  });

  ipcMain.handle('openExternal', (_e, url: string) => {
    if (/^https:\/\/(discord\.com|github\.com)\//.test(url)) return shell.openExternal(url);
  });
}

const safeName = (name: string) => name.replace(/[<>:"/\\|?*\x00-\x1f]/g, '').trim() || 'Server';

// MARK: Window

function createWindow() {
  window = new BrowserWindow({
    width: 1280,
    height: 820,
    minWidth: 900,
    minHeight: 560,
    title: 'Year in Review',
    backgroundColor: '#1e1f22',
    autoHideMenuBar: true,
    icon: path.join(__dirname, '..', 'build', 'icon.png'),
    webPreferences: { preload: path.join(__dirname, 'preload.js'), contextIsolation: true, nodeIntegration: false, sandbox: true },
  });
  window.loadFile(path.join(__dirname, 'index.html'));
  window.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https:\/\/(discord\.com|github\.com)\//.test(url)) shell.openExternal(url);
    return { action: 'deny' };
  });
  window.on('closed', () => { window = null; });
}

app.whenReady().then(() => {
  store = new ArchiveStore(archivesDir());
  startResultsWorker();
  registerIPC();
  createWindow();
});

app.on('window-all-closed', () => {
  // Let a running scan save what it has before quitting.
  if (scanWorker) {
    scanWorker.postMessage('cancel');
    scanWorker.on('exit', () => app.quit());
    setTimeout(() => app.quit(), 60_000);
  } else {
    app.quit();
  }
});
