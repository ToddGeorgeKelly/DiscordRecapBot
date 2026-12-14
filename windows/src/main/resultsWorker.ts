// Builds and keeps each saved server's results off the main thread, since big servers take seconds to crunch.
import { parentPort, workerData } from 'node:worker_threads';
import { ArchiveStore } from '../core/store';
import { ServerResults } from '../core/results';
import type { AwardSettings } from '../core/awards';
import type { LikeRule } from '../core/likes';

const store = new ArchiveStore(workerData.directory as string);
const results = new Map<string, ServerResults>();

function load(guildID: string): ServerResults | null {
  const archive = store.load(guildID);
  if (!archive) { results.delete(guildID); return null; }
  const built = new ServerResults(archive, {
    omitted: store.omitted(guildID),
    omitsFormerMembers: store.omitsFormerMembers(guildID),
    nsfwOverride: store.nsfwOverride(guildID),
    awardSettings: store.awardSettings(guildID),
    likeRule: store.likeRule(guildID),
  });
  results.set(guildID, built);
  return built;
}

function get(guildID: string): ServerResults {
  const r = results.get(guildID) ?? load(guildID);
  if (!r) throw new Error("Couldn't load this server's saved scan.");
  return r;
}

type Request = { id: number; type: string; guildID: string; value?: any };

const handlers: Record<string, (r: Request) => unknown> = {
  load: ({ guildID }) => load(guildID)?.snapshot() ?? null,
  forget: ({ guildID }) => { results.delete(guildID); return null; },
  setOmitted: ({ guildID, value }) => {
    const r = get(guildID);
    store.saveOmitted(guildID, value as string[]);
    r.setOmitted(new Set(value as string[]));
    return r.snapshot();
  },
  setOmitsFormerMembers: ({ guildID, value }) => {
    const r = get(guildID);
    store.saveOmitsFormerMembers(guildID, value as boolean);
    r.setOmitsFormerMembers(value as boolean);
    return r.snapshot();
  },
  setNSFWChannels: ({ guildID, value }) => {
    const r = get(guildID);
    const ids = value ? new Set(value as string[]) : null;
    store.saveNSFWOverride(guildID, ids);
    r.setNSFWChannels(ids);
    return r.snapshot();
  },
  setAwardSettings: ({ guildID, value }) => {
    const r = get(guildID);
    store.saveAwardSettings(guildID, value as AwardSettings);
    r.setAwardSettings(value as AwardSettings);
    return r.snapshot();
  },
  setLikeRule: ({ guildID, value }) => {
    const r = get(guildID);
    store.saveLikeRule(guildID, value as LikeRule);
    r.setLikeRule(value as LikeRule);
    return r.snapshot();
  },
  details: ({ guildID, value }) => get(guildID).details(value as string),
  csv: ({ guildID }) => get(guildID).csv(store.minMessages(guildID)),
};

parentPort!.on('message', (request: Request) => {
  try {
    const handler = handlers[request.type];
    if (!handler) throw new Error(`Unknown request ${request.type}`);
    parentPort!.postMessage({ id: request.id, result: handler(request) });
  } catch (error) {
    parentPort!.postMessage({ id: request.id, error: error instanceof Error ? error.message : String(error) });
  }
});
