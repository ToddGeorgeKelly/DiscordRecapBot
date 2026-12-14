import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { createRoot } from 'react-dom/client';
import type { ResultsSnapshot } from '../core/results';
import type { SavedServer } from '../core/store';
import { AFTER_HOURS_AWARDS, ALL_AWARDS } from '../core/awards';
import { type Guild, type Loaded, type ScanStatus, Sidebar } from './Sidebar';
import { LeaderboardPage } from './LeaderboardPage';
import { HaikuPage, LikesPage, ManageAwardsPage, NSFWPage, OmitPage, SetupGuide } from './SettingsPages';
import { Empty, type Selection, api, errorText } from './shared';
import type { ShowSnapshot } from '../core/showSnapshot';
import type { MusicSection } from '../core/showMusic';
import { AwardShowPage } from './AwardShowPage';
import { followStage } from './music';

function App() {
  const [token, setToken] = useState('');
  const [connecting, setConnecting] = useState(false);
  const [guilds, setGuilds] = useState<Guild[]>([]);
  const [selectedGuildID, setSelectedGuildID] = useState<string | null>(null);
  const [includeReactors, setIncludeReactors] = useState(true);
  const [scan, setScan] = useState<ScanStatus | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [servers, setServers] = useState<SavedServer[]>([]);
  const [results, setResults] = useState<Record<string, Loaded>>({});
  const [expanded, setExpandedSet] = useState<Set<string>>(new Set());
  const [selection, setSelection] = useState<Selection | null>(null);
  // Running award shows by server (null = not started), and the servers with a stage window open.
  const [shows, setShows] = useState<Record<string, ShowSnapshot | null>>({});
  const [stageGuilds, setStageGuilds] = useState<string[]>([]);
  const resultsRef = useRef(results);
  resultsRef.current = results;

  const setShow = useCallback((guildID: string, snapshot: ShowSnapshot | null) => {
    setShows((s) => ({ ...s, [guildID]: snapshot }));
  }, []);

  const loadShow = useCallback(async (guildID: string) => {
    try { setShow(guildID, await api.show('show:get', guildID)); } catch { /* the page says it couldn't load */ }
  }, [setShow]);

  useEffect(() => {
    const offShow = api.onShowChanged(({ guildID, snapshot }) => setShow(guildID, snapshot as ShowSnapshot | null));
    const offStages = api.onStagesChanged((ids) => { setStageGuilds(ids); ids.forEach(loadShow); });
    api.openStages().then(setStageGuilds);
    return () => { offShow(); offStages(); };
  }, []);

  // The music follows the newest open stage, as the Mac app's follows its stage window. "Starting soon", before the
  // show starts, plays the Stand by song.
  const musicGuild = stageGuilds[stageGuilds.length - 1];
  const musicSection: MusicSection | null = musicGuild ? (shows[musicGuild]?.musicSection ?? 'standBy') : null;
  useEffect(() => { followStage(musicSection); }, [musicSection]);

  const load = useCallback(async (guildID: string) => {
    setResults((r) => ({ ...r, [guildID]: 'loading' }));
    try {
      const snapshot: ResultsSnapshot | null = await api.results('load', guildID);
      setResults((r) => ({ ...r, [guildID]: snapshot ?? 'missing' }));
    } catch (e) {
      setResults((r) => ({ ...r, [guildID]: 'missing' }));
      setError(errorText(e));
    }
  }, []);

  const ensureLoaded = useCallback((guildID: string) => {
    if (resultsRef.current[guildID] === undefined) load(guildID);
  }, [load]);

  const setExpanded = useCallback((guildID: string, open: boolean) => {
    setExpandedSet((s) => { const n = new Set(s); if (open) n.add(guildID); else n.delete(guildID); return n; });
    if (open) ensureLoaded(guildID);
  }, [ensureLoaded]);

  const refreshServers = useCallback(async () => {
    const list: SavedServer[] = await api.listServers();
    setServers(list);
    return list;
  }, []);

  useEffect(() => {
    api.getToken().then(setToken);
    refreshServers().then((list) => { if (list[0]) setExpanded(list[0].guildID, true); });
    api.currentScan().then((id: string | null) => { if (id) setScan({ guildID: id, phase: 'scanning' }); });
    const offScan = api.onScanStatus((s) => {
      const status = s as ScanStatus;
      setScan(status.phase === 'idle' ? null : status);
      if (status.phase === 'idle') {
        if (status.error) setError(status.error);
        refreshServers();
        setExpandedSet((s) => new Set(s).add(status.guildID));
        load(status.guildID);
      }
    });
    const offServers = api.onServersChanged(() => { refreshServers(); });
    return () => { offScan(); offServers(); };
  }, []);

  const connect = async () => {
    setConnecting(true);
    try {
      const list: Guild[] = await api.connect(token);
      setGuilds(list);
      setError(list.length === 0 ? "The bot isn't in any servers yet. Use the invite link from step 4." : null);
      const first = selectedGuildID ?? list[0]?.id ?? null;
      setSelectedGuildID(first);
      if (first) ensureLoaded(first);
    } catch (e) {
      setError(errorText(e));
    } finally {
      setConnecting(false);
    }
  };

  const pickGuild = (id: string) => { setSelectedGuildID(id); ensureLoaded(id); };

  const startScan = () => {
    const guild = guilds.find((g) => g.id === selectedGuildID);
    if (!guild) return;
    setError(null);
    setScan({ guildID: guild.id, phase: 'finding' });
    api.startScan({ token, guildID: guild.id, guildName: guild.name, includeReactors });
  };

  const startOver = async () => {
    if (!selectedGuildID) return;
    if (await api.startOver(selectedGuildID)) {
      setResults((r) => { const n = { ...r }; delete n[selectedGuildID]; return n; });
      if (selection?.guildID === selectedGuildID) setSelection(null);
    }
  };

  const change = async (type: string, guildID: string, value: unknown) => {
    try {
      const snapshot: ResultsSnapshot = await api.results(type, guildID, value);
      setResults((r) => ({ ...r, [guildID]: snapshot }));
    } catch (e) {
      setError(`Couldn't save that change: ${errorText(e)}`);
    }
  };

  const snapshot = selection ? results[selection.guildID] : undefined;
  const current = typeof snapshot === 'object' ? snapshot : undefined;

  return (
    <div className="app">
      <Sidebar token={token} setToken={setToken} connecting={connecting} onConnect={connect} guilds={guilds}
        selectedGuildID={selectedGuildID} setSelectedGuildID={pickGuild} scan={scan} includeReactors={includeReactors}
        setIncludeReactors={setIncludeReactors} onScan={startScan} onCancelScan={() => api.cancelScan()} onStartOver={startOver}
        error={error} servers={servers} results={results} expanded={expanded} setExpanded={setExpanded}
        selection={selection} select={setSelection} />
      <main className="detail">
        {current && (
          <div className="toolbar">
            <span className="toolbar-title">{current.guildName}</span>
            <button className="button subtle" onClick={() => api.exportCSV(current.guildID, current.guildName)}>Export leaderboards (CSV)</button>
            <button className="button subtle" onClick={() => api.exportJSON(current.guildID, current.guildName)}>Export raw data (JSON)</button>
          </div>
        )}
        <div className="detail-scroll">
          {selection?.page.kind === 'awardShow' && current ? (
            <AwardShowPage key={current.guildID} snapshot={current} show={shows[current.guildID]} setShow={setShow}
              loadShow={loadShow} hasToken={token.trim() !== ''} />
          ) : (
            <Detail selection={selection} snapshot={current} hasServers={servers.length > 0} change={change} />
          )}
        </div>
      </main>
    </div>
  );
}

function Detail({ selection, snapshot, hasServers, change }: {
  selection: Selection | null; snapshot?: ResultsSnapshot; hasServers: boolean;
  change: (type: string, guildID: string, value: unknown) => void;
}) {
  const users = useMemo(() => new Map((snapshot?.users ?? []).map((u) => [u.id, u])), [snapshot]);
  if (!selection || !snapshot) {
    return hasServers
      ? <Empty icon="🏆" title="Pick an award" text="Choose an award or stat on the left to see who's on top (or bottom)." />
      : <SetupGuide />;
  }
  const { guildID, page } = selection;
  switch (page.kind) {
    case 'omitted':
      return <OmitPage snapshot={snapshot} onOmitted={(ids) => change('setOmitted', guildID, ids)}
        onFormer={(on) => change('setOmitsFormerMembers', guildID, on)} />;
    case 'manageAwards':
      return <ManageAwardsPage snapshot={snapshot} onChange={(s) => change('setAwardSettings', guildID, s)} />;
    case 'nsfwChannels':
      return <NSFWPage snapshot={snapshot} onChange={(ids) => change('setNSFWChannels', guildID, ids)} />;
    case 'likes':
      return <LikesPage snapshot={snapshot} onChange={(rule) => change('setLikeRule', guildID, rule)} />;
    case 'haikus':
      return <HaikuPage snapshot={snapshot} />;
    case 'awardShow':
      return null;
    case 'award':
    case 'board': {
      const boards = [...snapshot.boards, ...snapshot.afterHoursBoards];
      const award = page.kind === 'award' ? [...ALL_AWARDS, ...AFTER_HOURS_AWARDS].find((a) => a.id === page.id) : undefined;
      const board = boards.find((b) => b.id === (award ? award.boardID : page.id));
      if (!board) return <Empty icon="📊" title="Nothing here yet" />;
      return (
        <LeaderboardPage key={`${guildID}/${page.kind}/${page.id}`} guildID={guildID} board={board} award={award}
          singleMessages={award?.singleMessageBoardID ? snapshot.boards.find((b) => b.id === award.singleMessageBoardID) : undefined}
          users={users} likeRule={snapshot.likeRule} nsfwChannels={new Set(snapshot.nsfwChannelIDs)} />
      );
    }
  }
}

createRoot(document.getElementById('root')!).render(<App />);
