import { useState } from 'react';
import type { ResultsSnapshot } from '../core/results';
import type { SavedServer } from '../core/store';
import type { ScanProgress } from '../core/scanner';
import { AFTER_HOURS_AWARDS, ALL_AWARDS, type Award, winner } from '../core/awards';
import { RAW_STAT_CATEGORIES } from '../core/types';
import { PersonAvatar, type Page, type Selection, samePage } from './shared';
import { LIKE_MODE_TITLES } from '../core/likes';

export interface Guild { id: string; name: string }

export interface ScanStatus {
  guildID: string;
  phase: 'idle' | 'finding' | 'scanning' | 'saving';
  progress?: ScanProgress;
  error?: string | null;
}

export type Loaded = ResultsSnapshot | 'loading' | 'missing';

interface Props {
  token: string;
  setToken: (t: string) => void;
  connecting: boolean;
  onConnect: () => void;
  guilds: Guild[];
  selectedGuildID: string | null;
  setSelectedGuildID: (id: string) => void;
  scan: ScanStatus | null;
  includeReactors: boolean;
  setIncludeReactors: (v: boolean) => void;
  onScan: () => void;
  onCancelScan: () => void;
  onStartOver: () => void;
  error: string | null;
  servers: SavedServer[];
  results: Record<string, Loaded>;
  expanded: Set<string>;
  setExpanded: (guildID: string, open: boolean) => void;
  selection: Selection | null;
  select: (s: Selection) => void;
}

const CATEGORY_ICONS: Record<string, string> = {
  Activity: '💬', Reactions: '🙂', Style: '🔤', Timing: '🕒', Pairs: '👥', 'Server-wide': '🗄️', 'House Rules': '🪄',
};

export function Sidebar(p: Props) {
  const scanning = p.scan !== null && p.scan.phase !== 'idle';
  const selectedGuild = p.guilds.find((g) => g.id === p.selectedGuildID);
  const targetResults = p.selectedGuildID ? p.results[p.selectedGuildID] : undefined;
  const target = typeof targetResults === 'object' ? targetResults : undefined;

  return (
    <nav className="sidebar">
      <div className="sidebar-scroll">
        <div className="app-title">Year in Review</div>

        <section className="side-section">
          <h3>Connect</h3>
          <form onSubmit={(e) => { e.preventDefault(); p.onConnect(); }} className="connect">
            <input type="password" placeholder="Bot token" value={p.token} autoComplete="off" spellCheck={false}
              onChange={(e) => p.setToken(e.target.value)} />
            <button type="submit" className="button" disabled={!p.token.trim() || p.connecting}>
              {p.connecting ? 'Connecting…' : 'Connect'}
            </button>
          </form>
          {p.guilds.length > 0 && (
            <label className="field">
              <span>Server</span>
              <select value={p.selectedGuildID ?? ''} disabled={scanning} onChange={(e) => p.setSelectedGuildID(e.target.value)}>
                {p.guilds.map((g) => <option key={g.id} value={g.id}>{g.name}</option>)}
              </select>
            </label>
          )}
        </section>

        {selectedGuild && (
          <section className="side-section">
            <h3>Scan 2026</h3>
            {scanning && p.scan?.guildID === selectedGuild.id ? (
              <ScanProgressView status={p.scan!} onCancel={p.onCancelScan} />
            ) : scanning ? (
              <p className="caption">Another server is scanning. One at a time.</p>
            ) : (
              <>
                <label className="toggle" title="Needed for 'Reactions given'. Costs one extra request per emoji per message.">
                  <input type="checkbox" checked={p.includeReactors} onChange={(e) => p.setIncludeReactors(e.target.checked)} />
                  Track who reacted (slower)
                </label>
                <button className="button prominent" onClick={p.onScan}>{scanButtonTitle(target)}</button>
                {target && <button className="button destructive" onClick={p.onStartOver}>Start Over</button>}
              </>
            )}
            {target && <ArchiveSummary snapshot={target} />}
          </section>
        )}

        {p.error && <div className="error-banner">⚠️ {p.error}</div>}

        {p.servers.map((server) => {
          const open = p.expanded.has(server.guildID);
          const loaded = p.results[server.guildID];
          return (
            <section className="side-section server" key={server.guildID}>
              <button className="server-header" onClick={() => p.setExpanded(server.guildID, !open)} aria-expanded={open}>
                <span className={`chevron ${open ? 'open' : ''}`}>›</span>
                {server.guildName}
              </button>
              {open && (
                loaded === 'loading' || loaded === undefined ? (
                  <div className="crunching"><span className="spinner" /> Crunching the numbers…</div>
                ) : loaded === 'missing' ? (
                  <p className="caption">Couldn't load this server's saved scan.</p>
                ) : (
                  <ServerRows snapshot={loaded} selection={p.selection} select={p.select} />
                )
              )}
            </section>
          );
        })}
      </div>
    </nav>
  );
}

function scanButtonTitle(target?: ResultsSnapshot) {
  if (!target) return 'Scan Server';
  return target.channels.some((c) => c.status === 'pending') ? 'Resume Scan' : 'Rescan New Channels';
}

function ScanProgressView({ status, onCancel }: { status: ScanStatus; onCancel: () => void }) {
  const progress = status.progress;
  if (status.phase === 'finding' || !progress) {
    return <div className="crunching"><span className="spinner" /> Finding channels…</div>;
  }
  return (
    <div className="scan-progress">
      <progress value={progress.channelsDone} max={Math.max(progress.channelsTotal, 1)} />
      <div className="scan-channels">{progress.channelNames.map((n) => `#${n}`).join(', ') || (status.phase === 'saving' ? 'Saving…' : '')}</div>
      <div className="caption">
        {progress.channelsDone} of {progress.channelsTotal} channels done · {progress.messagesCollected.toLocaleString('en-US')} messages
      </div>
      <button className="button" onClick={onCancel} disabled={status.phase === 'saving'}>
        {status.phase === 'saving' ? 'Saving…' : 'Stop (progress is saved)'}
      </button>
    </div>
  );
}

function ArchiveSummary({ snapshot }: { snapshot: ResultsSnapshot }) {
  const done = snapshot.channels.filter((c) => c.status === 'complete').length;
  const blocked = snapshot.channels.filter((c) => c.status === 'noAccess').length;
  return (
    <div className="caption summary">
      <div className="primary-text">{snapshot.messageCount.toLocaleString('en-US')} messages from {snapshot.users.length} people</div>
      <div>{done} of {snapshot.channels.length} channels scanned{blocked > 0 ? ` · ${blocked} not readable` : ''}</div>
    </div>
  );
}

function ServerRows({ snapshot, selection, select }: { snapshot: ResultsSnapshot; selection: Selection | null; select: (s: Selection) => void }) {
  const [toggled, setToggled] = useState<Set<string>>(new Set());
  const guildID = snapshot.guildID;
  const users = new Map(snapshot.users.map((u) => [u.id, u]));
  const isSelected = (page: Page) => selection?.guildID === guildID && samePage(selection.page, page);
  const row = (page: Page, icon: string, label: string) => (
    <button className={`row ${isSelected(page) ? 'selected' : ''}`} onClick={() => select({ guildID, page })}>
      <span className="row-icon">{icon}</span><span className="row-label">{label}</span>
    </button>
  );
  const group = (title: string, openByDefault: boolean, children: () => React.ReactNode) => {
    const open = toggled.has(title) !== openByDefault;
    const flip = () => setToggled((t) => { const n = new Set(t); if (n.has(title)) n.delete(title); else n.add(title); return n; });
    return (
      <div className="group" key={title}>
        <button className="group-header" onClick={flip} aria-expanded={open}>
          <span className={`chevron ${open ? 'open' : ''}`}>›</span>{title}
        </button>
        {open && <div className="group-body">{children()}</div>}
      </div>
    );
  };
  const shown = new Set(snapshot.shownAwardIDs);
  const awardRows = (awards: Award[], boards: typeof snapshot.boards) => awards.filter((a) => shown.has(a.id)).map((award) => {
    const best = winner(award, boards);
    const page: Page = { kind: 'award', id: award.id };
    return (
      <button key={award.id} className={`row award-row ${isSelected(page) ? 'selected' : ''}`} onClick={() => select({ guildID, page })}>
        <span className="row-label">{award.emoji}&nbsp; {award.name}</span>
        <span className="row-winner">
          {best && <PersonAvatar entry={best} users={users} size={14} />}
          {best?.label ?? 'No winner yet'}
        </span>
      </button>
    );
  });

  return (
    <div className="server-rows">
      {row({ kind: 'omitted' }, '🙈', `Omitted people (${snapshot.omitted.length})`)}
      {row({ kind: 'manageAwards' }, '🎛️', 'Manage awards')}
      {row({ kind: 'awardShow' }, '📺', 'Award show')}
      {row({ kind: 'likes' }, '❤️', `Likes: ${LIKE_MODE_TITLES[snapshot.likeRule.mode]}`)}
      {group('Awards', true, () => awardRows(ALL_AWARDS, snapshot.boards))}
      {group('🔞 After Hours', false, () => (
        <>
          {row({ kind: 'nsfwChannels' }, '🙈', `NSFW channels (${snapshot.nsfwChannelIDs.length})`)}
          {snapshot.nsfwChannelIDs.length === 0
            ? <p className="caption indent">No NSFW channels yet. Rescan to read Discord's age-restricted flags, or pick channels above.</p>
            : awardRows(AFTER_HOURS_AWARDS, snapshot.afterHoursBoards)}
        </>
      ))}
      {group('Poetry Corner', true, () => row({ kind: 'haikus' }, '🍃', `Accidental Haikus (${snapshot.haikus.length})`))}
      {RAW_STAT_CATEGORIES.map((category) => {
        const boards = snapshot.boards.filter((b) => b.category === category);
        if (!boards.length) return null;
        return group(`Raw Stats · ${category}`, false, () => boards.map((b) => (
          <span key={b.id}>{row({ kind: 'board', id: b.id }, CATEGORY_ICONS[category] ?? '📊', b.title)}</span>
        )));
      })}
    </div>
  );
}
