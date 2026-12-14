// The app's main process: the window, the bot token, scans, and the results worker.
import { app, BrowserWindow, dialog, ipcMain, net, protocol, safeStorage, shell } from 'electron';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { pathToFileURL } from 'node:url';
import { Worker } from 'node:worker_threads';
import { ArchiveStore } from '../core/store';
import { DiscordClient } from '../core/discord';
import type { ScanProgress } from '../core/scanner';
import { MusicLibrary } from '../core/musicLibrary';
import type { MusicSection, MusicSettings } from '../core/showMusic';

// Lets tests point the app at a scratch folder.
if (process.env.RECAP_USER_DATA) app.setPath('userData', process.env.RECAP_USER_DATA);

// The show's songs are served to the window from the app's Music folder under their own scheme, so the page never
// gets file:// access. Streaming lets a song seek and loop.
protocol.registerSchemesAsPrivileged([{ scheme: 'recap-music', privileges: { standard: true, secure: true, stream: true } }]);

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
  resultsWorker.on('message', ({ id, result, error, event, guildID, snapshot }) => {
    // A show that changed on its own: votes read from chat, or a reveal that waited on its last read.
    if (event === 'show') { broadcast('show:changed', { guildID, snapshot }); return; }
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
  // Reading votes from chat needs the bot token.
  ask('setToken', '', loadToken()).catch(() => {});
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

/** To the main window and every stage window. */
function broadcast(channel: string, payload?: unknown) {
  send(channel, payload);
  for (const stage of stages.values()) stage.webContents.send(channel, payload);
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
    await ask('setToken', '', trimmed);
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

  // MARK: The award show

  // Any change from either window goes to both, so the host page and the stage never disagree.
  ipcMain.handle('show', async (_e, type: string, guildID: string, value?: unknown) => {
    const result = await ask(type, guildID, value);
    if (type === 'show:start' || type === 'show:standBy') broadcast('show:changed', { guildID, snapshot: result });
    if (type === 'show:update') broadcast('show:changed', { guildID, snapshot: result.snapshot });
    return result;
  });

  ipcMain.handle('stage:open', (_e, guildID: string) => openStage(guildID));
  ipcMain.handle('stage:openGuilds', () => [...stages.keys()]);
  ipcMain.handle('stage:toggleFullScreen', (e) => {
    const stage = BrowserWindow.fromWebContents(e.sender);
    stage?.setFullScreen(!stage.isFullScreen());
  });
  // M on the stage mutes the music, which plays from the main window.
  ipcMain.handle('music:toggleMute', () => send('music:toggleMute'));

  // The music director runs in the main window and reaches its folder through these. Synchronous, like the Mac's
  // MusicLibrary calls, so the director's code stays the same.
  ipcMain.on('music:load', (e) => { e.returnValue = music.load(); });
  ipcMain.on('music:save', (e, settings: MusicSettings) => {
    try { music.save(settings); e.returnValue = null; } catch (error) { e.returnValue = String(error); }
  });
  ipcMain.on('music:import', (e, source: string, section: MusicSection, settings: MusicSettings) => {
    try { e.returnValue = { settings: music.importSong(source, section, settings) }; } catch (error) {
      e.returnValue = { error: error instanceof Error ? error.message : String(error) };
    }
  });
  ipcMain.on('music:clear', (e, section: MusicSection, settings: MusicSettings) => {
    try { e.returnValue = { settings: music.clear(section, settings) }; } catch (error) {
      e.returnValue = { error: error instanceof Error ? error.message : String(error) };
    }
  });
  ipcMain.handle('music:pickFile', async () => {
    // Chromium can't play AIFF, so only what the stage can play is offered.
    const result = await dialog.showOpenDialog(window!, {
      properties: ['openFile'], filters: [{ name: 'Audio', extensions: ['mp3', 'm4a', 'wav'] }],
    });
    return result.canceled ? null : result.filePaths[0] ?? null;
  });
}

// MARK: Music

let music: MusicLibrary;
const musicDir = () => path.join(app.getPath('userData'), 'Music');

/** recap-music://song/<file name> → that file in the Music folder, and nothing outside it. */
function serveMusic() {
  protocol.handle('recap-music', (request) => {
    const name = decodeURIComponent(new URL(request.url).pathname.replace(/^\//, ''));
    if (!name || name !== path.basename(name)) return new Response('Not found', { status: 404 });
    return net.fetch(pathToFileURL(path.join(musicDir(), name)).toString(), { headers: request.headers });
  });
}

// MARK: Stage windows

/** Each server's open stage window. */
const stages = new Map<string, BrowserWindow>();

/** Opens (or brings forward) a server's stage: a 1920×1080 stage scaled to fit, for OBS or a Discord screen share. */
function openStage(guildID: string) {
  const open = stages.get(guildID);
  if (open) { open.show(); open.focus(); return; }
  const stage = new BrowserWindow({
    width: 1280,
    height: 720 + 32,
    minWidth: 480,
    minHeight: 300,
    title: 'Stage',
    backgroundColor: '#000000',
    autoHideMenuBar: true,
    icon: path.join(__dirname, '..', 'build', 'icon.png'),
    webPreferences: { preload: path.join(__dirname, 'preload.js'), contextIsolation: true, nodeIntegration: false, sandbox: true,
      // The stage keeps its animations and music timing when it's behind other windows (it's usually being captured).
      backgroundThrottling: false },
  });
  stage.setContentSize(1280, 720);
  stage.loadFile(path.join(__dirname, 'stage.html'), { query: { guildID } });
  stage.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
  stages.set(guildID, stage);
  send('stage:changed', [...stages.keys()]);
  stage.on('closed', () => {
    stages.delete(guildID);
    send('stage:changed', [...stages.keys()]);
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
  // The stages go with the main window: it's where the show is run from, and where the music plays.
  window.on('closed', () => {
    window = null;
    for (const stage of stages.values()) stage.close();
  });
}

app.whenReady().then(() => {
  store = new ArchiveStore(archivesDir());
  music = new MusicLibrary(musicDir());
  serveMusic();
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
