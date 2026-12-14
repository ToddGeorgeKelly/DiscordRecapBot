// The only bridge between the window and the main process.
import { contextBridge, ipcRenderer } from 'electron';

const api = {
  getToken: (): Promise<string> => ipcRenderer.invoke('token:get'),
  connect: (token: string) => ipcRenderer.invoke('connect', token),
  listServers: () => ipcRenderer.invoke('servers:list'),
  startScan: (args: { token: string; guildID: string; guildName: string; includeReactors: boolean }) => ipcRenderer.invoke('scan:start', args),
  cancelScan: () => ipcRenderer.invoke('scan:cancel'),
  currentScan: () => ipcRenderer.invoke('scan:current'),
  startOver: (guildID: string) => ipcRenderer.invoke('scan:startOver', guildID),
  results: (type: string, guildID: string, value?: unknown) => ipcRenderer.invoke('results', type, guildID, value),
  exportCSV: (guildID: string, name: string) => ipcRenderer.invoke('export:csv', guildID, name),
  exportJSON: (guildID: string, name: string) => ipcRenderer.invoke('export:json', guildID, name),
  openArchives: () => ipcRenderer.invoke('openArchives'),
  openExternal: (url: string) => ipcRenderer.invoke('openExternal', url),
  onScanStatus: (listener: (status: unknown) => void) => {
    const handler = (_: unknown, status: unknown) => listener(status);
    ipcRenderer.on('scan:status', handler);
    return () => ipcRenderer.removeListener('scan:status', handler);
  },
  onServersChanged: (listener: () => void) => {
    const handler = () => listener();
    ipcRenderer.on('servers:changed', handler);
    return () => ipcRenderer.removeListener('servers:changed', handler);
  },

  // The award show. `type` is one of the results worker's show:… requests.
  show: (type: string, guildID: string, value?: unknown) => ipcRenderer.invoke('show', type, guildID, value),
  onShowChanged: (listener: (change: { guildID: string; snapshot: unknown }) => void) => on('show:changed', listener),
  openStage: (guildID: string) => ipcRenderer.invoke('stage:open', guildID),
  openStages: (): Promise<string[]> => ipcRenderer.invoke('stage:openGuilds'),
  onStagesChanged: (listener: (guildIDs: string[]) => void) => on('stage:changed', listener),
  toggleFullScreen: () => ipcRenderer.invoke('stage:toggleFullScreen'),

  // Show music: the director runs in the main window; its songs live in the main process's Music folder.
  music: {
    load: () => ipcRenderer.sendSync('music:load'),
    save: (settings: unknown): string | null => ipcRenderer.sendSync('music:save', settings),
    importSong: (source: string, section: string, settings: unknown) => ipcRenderer.sendSync('music:import', source, section, settings),
    clear: (section: string, settings: unknown) => ipcRenderer.sendSync('music:clear', section, settings),
    pickFile: (): Promise<string | null> => ipcRenderer.invoke('music:pickFile'),
    toggleMute: () => ipcRenderer.invoke('music:toggleMute'),
    onToggleMute: (listener: () => void) => on('music:toggleMute', listener),
  },
};

function on<T>(channel: string, listener: (payload: T) => void) {
  const handler = (_: unknown, payload: T) => listener(payload);
  ipcRenderer.on(channel, handler);
  return () => { ipcRenderer.removeListener(channel, handler); };
}

contextBridge.exposeInMainWorld('recap', api);
export type RecapAPI = typeof api;
