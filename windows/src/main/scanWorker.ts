// Runs one server scan off the main thread, saving checkpoints so a stopped scan resumes where it left off.
import { parentPort, workerData } from 'node:worker_threads';
import { ArchiveStore } from '../core/store';
import { CancelledError, DiscordClient } from '../core/discord';
import { newArchive, scan } from '../core/scanner';

const { token, guildID, guildName, includeReactors, directory, rangeStart, rangeEnd } = workerData as {
  token: string; guildID: string; guildName: string; includeReactors: boolean; directory: string; rangeStart: number; rangeEnd: number;
};

const store = new ArchiveStore(directory);
const controller = new AbortController();
parentPort!.on('message', (m) => { if (m === 'cancel') controller.abort(); });

async function run() {
  let archive;
  try {
    archive = store.load(guildID) ?? newArchive(guildID, guildName, rangeStart, rangeEnd);
  } catch {
    archive = newArchive(guildID, guildName, rangeStart, rangeEnd);
  }
  archive.guildName = guildName;
  let lastSave = Date.now();
  let error: string | null = null;
  try {
    await scan(new DiscordClient(token, controller.signal), archive, {
      includeReactors,
      signal: controller.signal,
      onProgress: (progress) => parentPort!.postMessage({ type: 'progress', progress }),
      onCheckpoint: (snapshot) => {
        // At most every 30 seconds, so big archives don't spend all their time saving.
        if (Date.now() - lastSave < 30_000) return;
        store.save(snapshot);
        lastSave = Date.now();
      },
    });
  } catch (e) {
    if (!(e instanceof CancelledError)) error = e instanceof Error ? e.message : String(e);
  }
  parentPort!.postMessage({ type: 'saving' });
  store.save(archive);
  parentPort!.postMessage({ type: 'done', error });
}

run();
