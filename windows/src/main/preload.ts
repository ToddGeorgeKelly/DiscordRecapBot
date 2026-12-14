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
};

contextBridge.exposeInMainWorld('recap', api);
export type RecapAPI = typeof api;
