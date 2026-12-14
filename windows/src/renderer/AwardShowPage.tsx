// The host's control page for one server's awards show. A pinned header holds the show-level actions and a
// Live | Settings switch: Live drives the stage and reads votes; Settings is the setup, still editable mid-show.
// Ported from AwardShowHostView.swift, HostLivePane.swift, HostSettingsPane.swift, and MusicSettingsSection.swift.
// Slide posting and winner roles aren't in the Windows port, so their prompts, statuses, and sections are left out.
import { useEffect, useMemo, useRef, useState } from 'react';
import type { ResultsSnapshot, UserInfo } from '../core/results';
import type { ShowSnapshot, TileView, HaikuView } from '../core/showSnapshot';
import { namesList } from '../core/showSnapshot';
import type { ShowAction, ShowSettings, SuggestionView } from '../main/showHost';
import { GUESS_MODE_TITLES, type GuessMode } from '../core/showTile';
import { SCORING_MODES, SCORING_MODE_TITLES, type ScoringSettings, DEFAULT_SCORING_MIN_MESSAGES, SPOTLIGHT_RANGE } from '../core/scoring';
import { RARE_MODE_TITLES, type RareMode, type RareRule } from '../core/shareOfTotal';
import { MUSIC_SECTIONS, MUSIC_SECTION_TITLES, type MusicSection, sectionVolume } from '../core/showMusic';
import { standardCompare } from '../core/text';
import { Avatar, api, errorText } from './shared';
import { changeMusic, useMusic } from './music';

type Pane = 'Live' | 'Settings';

interface Props {
  snapshot: ResultsSnapshot;
  show: ShowSnapshot | null | undefined;
  setShow: (guildID: string, show: ShowSnapshot | null) => void;
  loadShow: (guildID: string) => void;
  hasToken: boolean;
}

export function AwardShowPage({ snapshot, show, setShow, loadShow, hasToken }: Props) {
  const guildID = snapshot.guildID;
  const [pane, setPane] = useState<Pane>('Live');
  const [confirmingRestart, setConfirmingRestart] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const users = useMemo(() => new Map(snapshot.users.map((u) => [u.id, u])), [snapshot]);

  useEffect(() => { if (show === undefined) loadShow(guildID); }, [guildID]);

  const start = async () => {
    try {
      setShow(guildID, await api.show('show:start', guildID));
      setPane('Live');
      setError(null);
    } catch (e) { setError(`Couldn't start the show: ${errorText(e)}`); }
  };
  /** Changes the running show. Returns who a typed prediction counted for. */
  const update = async (action: ShowAction): Promise<string | undefined> => {
    try {
      const result: { snapshot: ShowSnapshot | null; matched?: string } = await api.show('show:update', guildID, action);
      setShow(guildID, result.snapshot);
      return result.matched;
    } catch (e) { setError(errorText(e)); return undefined; }
  };

  const running = !!show;
  // Before the show starts there's nothing live to drive, so only Settings shows.
  const shown: Pane = running ? pane : 'Settings';

  return (
    <div className="host">
      <header className="host-header">
        <div className="host-title">
          <div className="strong">Award show · {snapshot.guildName}</div>
          {show
            ? <div className={`host-status ${show.voting.predicting ? 'live' : ''}`} title={show.status}>📡 On stage: {show.status}</div>
            : <div className="host-status">☑️ Not started · set it up below, then Start the Show</div>}
        </div>
        {running ? (
          <>
            <div className="segmented">
              {(['Live', 'Settings'] as Pane[]).map((p) => (
                <button key={p} className={pane === p ? 'on' : ''} onClick={() => setPane(p)}>{p}</button>
              ))}
            </div>
            <button className="button" onClick={() => api.openStage(guildID)}>🖥️ Open Stage</button>
            <button className="button subtle" onClick={() => setConfirmingRestart(true)}>Restart Show…</button>
          </>
        ) : (
          <button className="button prominent large" onClick={start}>▶ Start the Show</button>
        )}
      </header>
      {confirmingRestart && (
        <div className="confirm-bar">
          <div>
            <div className="strong">Restart the show?</div>
            <div className="caption">Every tile goes back to not run and all predictions and points are cleared. Award, omit, host, max awards, and scoring changes since the show started are picked up.</div>
          </div>
          <button className="button" onClick={() => setConfirmingRestart(false)}>Cancel</button>
          <button className="button danger" onClick={() => { setConfirmingRestart(false); start(); }}>Restart</button>
        </div>
      )}
      {error && <div className="error-banner">⚠️ {error}</div>}
      <div className="host-body">
        {shown === 'Live' && show
          ? <LivePane show={show} users={users} update={update} hasToken={hasToken} snapshot={snapshot} />
          : <SettingsPane snapshot={snapshot} show={show ?? null} users={users} />}
      </div>
    </div>
  );
}

// MARK: Live

function LivePane({ show, users, update, hasToken, snapshot }: {
  show: ShowSnapshot; users: Map<string, UserInfo>; update: (a: ShowAction) => Promise<string | undefined>;
  hasToken: boolean; snapshot: ResultsSnapshot;
}) {
  const current = show.award?.tile;
  const onAward = show.screen.kind === 'award';
  const canReveal = current?.state === 'predicting';

  // Ctrl+Enter reveals from here, as ⌘↩ does on the Mac.
  const revealRef = useRef(() => {});
  revealRef.current = () => { if (canReveal) update({ kind: 'reveal' }); };
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.ctrlKey && e.key === 'Enter') { e.preventDefault(); revealRef.current(); }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, []);

  return (
    <>
      <Section title="Stage">
        <div className="button-row">
          <button className="button prominent" disabled={!canReveal || show.isRevealing} onClick={() => update({ kind: 'reveal' })}>
            ✨ {show.isRevealing ? 'Revealing…' : 'Reveal'} <kbd>Ctrl+Enter</kbd>
          </button>
          <button className="button" disabled={show.screen.kind === 'grid'} onClick={() => update({ kind: 'backToGrid' })}>Back to Grid</button>
          <button className="button" disabled={!onAward || !current || current.state === 'notRun'}
            onClick={() => current && update({ kind: 'runAgain', id: current.id })}>↺ Run Again</button>
          <span className="spacer" />
          <button className="button" title={show.finalePlan} onClick={() => update({ kind: 'startFinale' })}>🏁 Finale</button>
        </div>
        {onAward && current?.state === 'predicting' && <VotingRow show={show} tile={current} update={update} />}
        {show.canShowChart && (
          <div className="button-row">
            {show.isShowingChart
              ? <button className="button" onClick={() => update({ kind: 'hideChart' })}>🏆 Back to Winner</button>
              : <button className="button" title="Swap the stage to bars for everyone on this award's board" onClick={() => update({ kind: 'showChart' })}>📊 Show Full Chart</button>}
          </div>
        )}
        {(show.screen.kind === 'haiku' || show.screen.kind === 'scoreboard') && (
          <div className="button-row">
            <span className="secondary">Finale</span>
            <span className="spacer" />
            <button className="button" onClick={() => update({ kind: 'previous' })}>‹ Previous</button>
            <button className="button" disabled={show.isLastSlide} onClick={() => update({ kind: 'advance' })}>Next ›</button>
          </div>
        )}
      </Section>

      <MusicLive show={show} />

      <Section title="Connections"
        footer="Chat is read every 2 seconds once you press Open Voting, until the reveal; Reveal reads it once more first. The vote channel is in Settings.">
        <ChatVotes show={show} hasToken={hasToken} snapshot={snapshot} />
      </Section>

      {show.voting.predicting && <Predictions show={show} users={users} update={update} />}

      <Section title="Awards" footer="Columns with only one or two awards tonight go in Other.">
        {show.columns.map((column) => {
          const done = column.tiles.filter((t) => t.state === 'revealed').length;
          return (
            <details key={column.key} className="disclosure">
              <summary>{column.title} ({done} of {column.tiles.length} done)</summary>
              {column.tiles.map((tile) => <TileRow key={tile.id} tile={tile} show={show} users={users} update={update} />)}
            </details>
          );
        })}
      </Section>

      <Section footer={[
        'Picked haikus play one at a time, in the order you picked them, before the prediction scoreboard. If nobody voted, the show ends on the last haiku, and with no haikus either, on a “That\'s a wrap!” screen.',
        'On the stage: click a tile to open it · right-click a revealed tile to run it again · Space reveals or moves on · Esc back to the grid · ← → step the finale · M mutes the music · F11 full screen · Ctrl+Enter reveals from here.',
      ]}>
        <details className="disclosure">
          <summary>Finale haikus ({show.finaleCount} picked)</summary>
          {show.haikus.length === 0
            ? <p className="secondary">No haikus found in this server.</p>
            : show.haikus.map((h) => <HaikuRow key={h.messageID} haiku={h} users={users} update={update} />)}
        </details>
      </Section>
    </>
  );
}

/** Winner or Number, then Open Voting. While voting is open: Stop Voting (keeps the guesses, unlocks the mode) and
 *  Restart Voting (wipes them and opens again). Stopped: Open Voting resumes, Restart Voting starts over. */
function VotingRow({ show, tile, update }: { show: ShowSnapshot; tile: TileView; update: (a: ShowAction) => void }) {
  const v = show.voting;
  const [confirming, setConfirming] = useState(false);
  const hasOpened = v.isVotingOpen || v.isVotingStopped;
  return (
    <>
      <div className="button-row">
        <div className={`segmented ${v.canChangeGuessMode ? '' : 'disabled'}`}
          title={v.canChangeGuessMode ? 'Winner: chat names who wins (+1). Number: chat guesses the winner\'s number (3/2/1 for the closest).' : 'Stop Voting to change the mode.'}>
          {(['winner', 'number'] as GuessMode[]).map((mode) => (
            <button key={mode} className={v.guessMode === mode ? 'on' : ''} disabled={!v.canChangeGuessMode}
              onClick={() => update({ kind: 'setGuessMode', mode })}>{GUESS_MODE_TITLES[mode]}</button>
          ))}
        </div>
        {v.isVotingOpen
          ? <button className="button warn" title="Close voting without revealing. The guesses in are kept, and you can change the mode."
              onClick={() => update({ kind: 'stopVoting' })}>⏹ Stop Voting</button>
          : <button className="button go" title={v.isVotingStopped ? 'Take guesses again, keeping the ones in. Guesses of the other mode don\'t count.' : ''}
              onClick={() => update({ kind: 'openVoting' })}>📣 {v.isVotingStopped ? 'Reopen Voting' : 'Open Voting'}</button>}
        {hasOpened && <button className="button" title="Wipe this award's guesses and open voting again" onClick={() => setConfirming(true)}>↻ Restart Voting</button>}
      </div>
      {confirming && (
        <div className="confirm-bar">
          <div>
            <div className="strong">Restart voting on {tile.name}?</div>
            <div className="caption">Every guess for this award is thrown away and voting opens again.</div>
          </div>
          <button className="button" onClick={() => setConfirming(false)}>Cancel</button>
          <button className="button danger" onClick={() => { setConfirming(false); update({ kind: 'restartVoting' }); }}>Wipe Guesses and Restart</button>
        </div>
      )}
      {v.guessMode === 'number' && tile.numberAnswer && (
        <>
          <LabeledRow label="Chat guesses">{tile.numberAnswer.question}</LabeledRow>
          <LabeledRow label="The answer (only you see this)">{tile.numberAnswer.text}</LabeledRow>
        </>
      )}
    </>
  );
}

/** Stand by, the playing song, and the master volume. Songs and each part's volume are in Settings → Music. */
function MusicLive({ show }: { show: ShowSnapshot }) {
  const music = useMusic();
  const standingBy = show.standingBy;
  const setStandingBy = (on: boolean) => api.show('show:standBy', show.guildID, on);
  const s = music.settings;
  return (
    <Section title="Music" footer="The music follows the stage while its window is open. M on the stage mutes it.">
      <div className="button-row">
        <button className={`button ${standingBy ? 'warn' : 'prominent'}`} onClick={() => setStandingBy(!standingBy)}
          title={standingBy ? 'Take Please stand by down; the stage goes back to where it was'
            : 'Cover the stage with Please stand by and play its song. Stage keys wait until you take it down.'}>
          {standingBy ? '📺 End Stand By' : '⏸ Stand By'}
        </button>
        <span className="spacer" />
        <button className="button" title="Play this part's song again from the start" onClick={() => changeMusic((m) => m.restart())}>⏮ Restart</button>
        <button className="button" disabled={music.isSkipped} title="Fade this song out; music comes back at the next part of the show, or on Restart"
          onClick={() => changeMusic((m) => m.skip())}>⏭ Skip</button>
      </div>
      <div className={`now-playing ${s.muted ? 'warn-text' : ''}`}>{s.muted ? '🔇' : '🎵'} {music.nowPlaying}</div>
      <div className="button-row">
        <button className={`button ${s.muted ? 'on' : ''}`} title="Mute the show music (M on the stage)" onClick={() => changeMusic((m) => m.toggleMute())}>🔇 Mute</button>
        <input type="range" min={0} max={1} step={0.01} value={s.masterVolume} aria-label="Music volume"
          onChange={(e) => changeMusic((m) => m.setMasterVolume(Number(e.target.value)))} />
        <span className="percent">{Math.round(s.masterVolume * 100)}%</span>
      </div>
    </Section>
  );
}

function ChatVotes({ show, hasToken, snapshot }: { show: ShowSnapshot; hasToken: boolean; snapshot: ResultsSnapshot }) {
  const [channelID, setChannelID] = useState<string | null>(null);
  useEffect(() => { api.show('show:settings', show.guildID).then((s: ShowSettings) => setChannelID(s.voteChannelID)); }, [show.guildID]);
  const status = show.chatVotes;
  let line: React.ReactNode;
  if (status) {
    line = (
      <div className="stack right">
        <span className={status.isProblem ? 'danger-text' : 'ok-text'}>{status.isProblem ? '⚠️' : '✅'} {status.text}</span>
        {status.note && <span className="caption warn">{status.note}</span>}
      </div>
    );
  } else if (channelID) {
    const name = snapshot.channels.find((c) => c.id === channelID)?.name ?? channelID;
    line = hasToken
      ? <span className="secondary">🕒 Votes are read from #{name} while an award takes predictions</span>
      : <span className="warn-text">⚠️ Connect with the bot token to read votes from chat</span>;
  } else {
    line = <span className="secondary">Pick a vote channel in Settings to read votes from chat</span>;
  }
  return <LabeledRow label="Chat votes">{line}</LabeledRow>;
}

function Predictions({ show, users, update }: {
  show: ShowSnapshot; users: Map<string, UserInfo>; update: (a: ShowAction) => Promise<string | undefined>;
}) {
  const v = show.voting;
  const [voterID, setVoterID] = useState('');
  const [pick, setPick] = useState('');
  const [feedback, setFeedback] = useState<{ text: string; matched: boolean } | null>(null);
  const isNumberRound = v.guessMode === 'number';
  // A new award in play starts without the last one's feedback.
  useEffect(() => setFeedback(null), [v.predicting]);
  const voters = useMemo(() => [...v.voters].sort((a, b) => standardCompare(a.name, b.name)), [v.voters]);
  const submit = async () => {
    if (!voterID || !pick.trim()) return;
    const matched = await update({ kind: 'enterPrediction', voterID, text: pick });
    setFeedback(matched !== undefined
      ? { text: isNumberRound ? `Counted ${matched}` : `Counted for ${matched}`, matched: true }
      : { text: isNumberRound ? 'No number in that' : "Didn't match anyone", matched: false });
    if (matched !== undefined) setPick('');
  };
  const award = show.columns.flatMap((c) => c.tiles).find((t) => t.id === v.predicting)?.name ?? 'this award';
  const person = (p: { id: string; name: string }) => (
    <span className="with-avatar"><Avatar user={users.get(p.id)} id={p.id} name={p.name} size={20} />{p.name}</span>
  );
  return (
    <Section title={`${isNumberRound ? 'Number guesses' : 'Predictions'} for ${award} (${v.votesIn.total})`}
      footer={isNumberRound
        ? 'Type a guess for someone who isn\'t in chat. It\'s read the same way chat messages are: the first number in it (1,500 · 1.5k · 42%). A newer guess replaces the voter\'s earlier one.'
        : 'Type a pick for someone who isn\'t in chat. Typed picks are matched the same way chat messages are: a display name or an @mention. A newer pick replaces the voter\'s earlier one.'}>
      <div className="button-row">
        <select value={voterID} onChange={(e) => setVoterID(e.target.value)} className="voter-picker">
          <option value="">Pick someone</option>
          {voters.map((voter) => <option key={voter.id} value={voter.id}>{voter.name}</option>)}
        </select>
        <input className="text-field grow" placeholder={isNumberRound ? 'A number, like 1,500 or 1.5k' : 'A name or @mention'}
          value={pick} onChange={(e) => setPick(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter') submit(); }} />
        <button className="button" disabled={!voterID || !pick.trim() || !v.isVotingOpen} onClick={submit}>Add</button>
      </div>
      {v.isVotingStopped
        ? <div className="secondary">⏸ Voting is stopped. Reopen Voting to take more guesses.</div>
        : !v.isVotingOpen && <div className="secondary">🔒 Press Open Voting to start taking guesses.</div>}
      {feedback && <div className={feedback.matched ? 'ok-text' : 'danger-text'}>{feedback.matched ? '✅' : '❌'} {feedback.text}</div>}
      {v.numberGuesses.map(({ voter, guess }) => (
        <LabeledRow key={voter.id} label={person(voter)}><span className="tabular">{guess}</span></LabeledRow>
      ))}
      {v.votes.map(({ voter, pick: picked }) => (
        <LabeledRow key={voter.id} label={person(voter)}>{person(picked)}</LabeledRow>
      ))}
    </Section>
  );
}

function TileRow({ tile, show, users, update }: {
  tile: TileView; show: ShowSnapshot; users: Map<string, UserInfo>; update: (a: ShowAction) => void;
}) {
  const v = show.voting;
  return (
    <div className="tile-row">
      <span className="grow">{tile.emoji}&nbsp; {tile.name}</span>
      {tile.state === 'notRun' && (
        <button className="button small" disabled={v.predicting !== null} onClick={() => update({ kind: 'select', id: tile.id })}>Open</button>
      )}
      {tile.state === 'predicting' && (
        <>
          <span className="warn-text">{v.isVotingOpen ? 'Taking predictions' : v.isVotingStopped ? 'Voting stopped' : 'Voting not open'}</span>
          <button className="button small" onClick={() => update({ kind: 'select', id: tile.id })}>Show</button>
        </>
      )}
      {tile.state === 'revealed' && (
        <>
          {tile.everyWinner.map((e) => e.people.length === 1
            ? <Avatar key={e.id} user={users.get(e.people[0])} id={e.people[0]} name={e.label} size={20} /> : null)}
          <span className="secondary">{namesList(tile.everyWinner)}</span>
          <button className="button small" onClick={() => update({ kind: 'select', id: tile.id })}>Show</button>
          <button className="button small" onClick={() => update({ kind: 'runAgain', id: tile.id })}>Run Again</button>
        </>
      )}
    </div>
  );
}

function HaikuRow({ haiku, users, update }: { haiku: HaikuView; users: Map<string, UserInfo>; update: (a: ShowAction) => void }) {
  return (
    <label className="haiku-pick">
      <input type="checkbox" checked={haiku.order !== null} onChange={() => update({ kind: 'toggleHaiku', id: haiku.messageID })} />
      <span className="stack">
        {haiku.order !== null && <span className="caption strong accent-text">#{haiku.order}</span>}
        <em>{haiku.lines.join(' / ')}</em>
        <span className="with-avatar caption">
          <Avatar user={users.get(haiku.authorID)} id={haiku.authorID} name={haiku.author} size={16} />— {haiku.author} · {haiku.channel}
        </span>
      </span>
    </label>
  );
}

// MARK: Settings

function SettingsPane({ snapshot, show, users }: { snapshot: ResultsSnapshot; show: ShowSnapshot | null; users: Map<string, UserInfo> }) {
  const guildID = snapshot.guildID;
  const [settings, setSettings] = useState<ShowSettings | null>(null);
  const [suggestion, setSuggestion] = useState<SuggestionView | null>(null);
  const [error, setError] = useState<string | null>(null);
  const running = show !== null;

  useEffect(() => { api.show('show:settings', guildID).then(setSettings, (e) => setError(errorText(e))); }, [guildID]);
  // The suggestion is about 15 dry runs, worked out in the results worker whenever what it depends on changes.
  const balanceKey = settings && JSON.stringify([settings.scoring, settings.maxAwardsPerPerson, snapshot.omitted, snapshot.omitsFormerMembers, snapshot.awardSettings]);
  useEffect(() => {
    if (!balanceKey) return;
    let current = true;
    api.show('show:suggestion', guildID).then((s: SuggestionView | null) => { if (current) setSuggestion(s); }, () => {});
    return () => { current = false; };
  }, [balanceKey]);

  const save = async (change: Partial<ShowSettings>) => {
    try {
      setSettings(await api.show('show:saveSetting', guildID, change));
      setError(null);
    } catch (e) { setError(`Couldn't save that setting: ${errorText(e)}`); }
  };

  if (!settings) return error ? <div className="error-banner">⚠️ {error}</div> : null;
  const scoring = settings.scoring;
  const setScoring = (edit: Partial<ScoringSettings>) => save({ scoring: { ...scoring, ...edit } });
  const restartBadge = running && <span className="restart-badge">↻ Applies on Restart Show</span>;

  return (
    <>
      {!running && (
        <p className="secondary intro">Run {snapshot.guildName}'s awards as a live game: open the stage window, share it in OBS or Discord, and let chat predict each winner.</p>
      )}
      {error && <div className="error-banner">⚠️ {error}</div>}

      <Section title="1  Host" badge={restartBadge} footer="You're left out of the prediction game: your own messages never count as votes.">
        <HostPicker users={snapshot.users} hostID={settings.hostID} onChange={(hostID) => save({ hostID })} />
      </Section>

      <Section title="2  Vote channel">
        <ChannelPicker snapshot={snapshot} channelID={settings.voteChannelID} onChange={(voteChannelID) => save({ voteChannelID })} />
        <p className="caption">Chat picks are read here while an award takes predictions. None: type them in by hand on the Live tab. The bot needs Read Message History and the Message Content intent.</p>
      </Section>

      <Section title="3  Scoring & limits" badge={restartBadge}
        footer="The share of total on rare awards applies right away; the rest takes effect on Restart Show. The CSV uses the scoring right away.">
        {suggestion && (
          <div className="balance-banner">
            <span className="balance-icon">⚖️</span>
            <div className="grow">
              <div className="strong">{suggestion.headline}</div>
              <div className="caption">{suggestion.summary}</div>
            </div>
            <button className="button prominent" title="Sets these scoring and max-award settings. A running show picks them up on Restart Show."
              onClick={() => save({ scoring: suggestion.scoring, ...(suggestion.suggestsMax ? { maxAwardsPerPerson: suggestion.maxAwards } : {}) })}>Apply</button>
          </div>
        )}
        <LabeledRow label="Scoring">
          <div className="segmented" title="Per message scores style and timing awards (Night Owl, Meme Lord…) by rate, so the biggest posters don't sweep them. Both gives each of those awards two winners: most overall and best per message. Volume, rare, and After Hours awards always stay totals. Takes effect on Restart Show.">
            {SCORING_MODES.map((mode) => (
              <button key={mode} className={scoring.mode === mode ? 'on' : ''} onClick={() => setScoring({ mode })}>{SCORING_MODE_TITLES[mode]}</button>
            ))}
          </div>
        </LabeledRow>
        {scoring.mode !== 'totals' && (
          <>
            <LabeledRow label="Min messages to qualify">
              <NumberField value={scoring.minMessages} placeholder={String(DEFAULT_SCORING_MIN_MESSAGES)}
                title="Only people with at least this many messages can win per message, so a handful of messages can't win on a tiny number."
                onCommit={(n) => setScoring({ minMessages: Math.max(1, n ?? DEFAULT_SCORING_MIN_MESSAGES) })} />
            </LabeledRow>
            {(settings.maxAwardsPerPerson ?? 0) > 0 && (
              <label className="form-line toggle" title="Off: a per-message win never uses up one of someone's max awards. On: winning both ways still counts as one.">
                <input type="checkbox" checked={scoring.perMessageWinsCountTowardCap}
                  onChange={(e) => setScoring({ perMessageWinsCountTowardCap: e.target.checked })} />
                Per-message wins count toward the max
              </label>
            )}
          </>
        )}
        {scoring.mode === 'both' && (
          <>
            <LabeledRow label={'Spotlight: ' + (scoring.spotlight !== null ? `${scoring.spotlight} big ${scoring.spotlight === 1 ? 'spot' : 'spots'} per person` : 'Off')}>
              <Stepper value={scoring.spotlight ?? 0} min={0} max={SPOTLIGHT_RANGE.max}
                onChange={(n) => setScoring({ spotlight: n < SPOTLIGHT_RANGE.min ? null : Math.min(n, SPOTLIGHT_RANGE.max) })} />
            </LabeledRow>
            <p className="caption">Someone who'd win more than this many awards most overall keeps the big spot on stage only where they lead most clearly; on the rest, the per-message winner takes it. Both still count for predictions.</p>
          </>
        )}
        <LabeledRow label="Max awards per person in the show">
          <NumberField value={settings.maxAwardsPerPerson} placeholder="No limit"
            title="Someone who'd win more keeps the ones they lead most clearly; the rest go to the next person. The sidebar still shows the true winners."
            onCommit={(n) => save({ maxAwardsPerPerson: n !== null && n > 0 ? n : null })} />
        </LabeledRow>
        {show && (show.maxAwardsPerPerson ?? 0) > 0 && (
          <LabeledRow label="Capped"><span className="secondary pre">{show.cappedPeople.length ? show.cappedPeople.join('\n') : 'Nobody hit the limit'}</span></LabeledRow>
        )}
        <RareShares rule={settings.rareShares} onChange={(rareShares) => save({ rareShares })} />
      </Section>

      <MusicSettings />
    </>
  );
}

/** "You are": the host @-picks themselves so their own messages never count as votes. Blank means nobody is skipped. */
function HostPicker({ users, hostID, onChange }: { users: UserInfo[]; hostID: string | null; onChange: (id: string | null) => void }) {
  const [text, setText] = useState('');
  const suggestions = useMemo(() => {
    const query = text.replace(/^@/, '').trim().toLowerCase();
    if (!query) return [];
    return users.filter((u) => !u.isBot && u.name.toLowerCase().includes(query))
      .sort((a, b) => standardCompare(a.name, b.name)).slice(0, 6);
  }, [text, users]);
  if (hostID) {
    const host = users.find((u) => u.id === hostID);
    return (
      <LabeledRow label="You are">
        <span className="chip tinted">
          <Avatar user={host} id={hostID} name={host?.name ?? hostID} size={18} /> @{host?.name ?? hostID}
          <button className="chip-x" aria-label="Clear host" onClick={() => onChange(null)}>✕</button>
        </span>
      </LabeledRow>
    );
  }
  const pick = (u: UserInfo) => { onChange(u.id); setText(''); };
  return (
    <div className="stack">
      <input className="text-field" placeholder="Type @ to find yourself (optional)" value={text}
        onChange={(e) => setText(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter' && suggestions[0]) pick(suggestions[0]); }} />
      {suggestions.length > 0 && (
        <div className="suggestions">
          {suggestions.map((u) => (
            <button key={u.id} className="suggestion" onClick={() => pick(u)}>
              <Avatar user={u} id={u.id} name={u.name} size={20} /> @{u.name}
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

/** The vote channel: the archive's channels, or one made after the last scan pasted in by ID. */
function ChannelPicker({ snapshot, channelID, onChange }: { snapshot: ResultsSnapshot; channelID: string | null; onChange: (id: string | null) => void }) {
  const OTHER = 'other';
  const [typing, setTyping] = useState(false);
  const [typed, setTyped] = useState('');
  const channels = [...snapshot.channels].sort((a, b) => standardCompare(a.name, b.name));
  const known = channelID === null || channels.some((c) => c.id === channelID);
  const commit = () => {
    const id = typed.trim();
    if (!/^\d+$/.test(id)) return;
    onChange(id);
    setTyping(false);
    setTyped('');
  };
  return (
    <div className="stack">
      <LabeledRow label="Vote channel">
        <select value={typing ? OTHER : channelID ?? ''} onChange={(e) => {
          const tag = e.target.value;
          setTyping(tag === OTHER);
          if (tag !== OTHER) onChange(tag || null);
        }}>
          <option value="">None (type predictions in by hand)</option>
          {channels.map((c) => <option key={c.id} value={c.id}>#{c.name}</option>)}
          {!known && <option value={channelID!}>Channel {channelID}</option>}
          <option disabled>──────────</option>
          <option value={OTHER}>Other channel ID…</option>
        </select>
      </LabeledRow>
      {typing && (
        <input className="text-field" autoFocus placeholder="Right-click the channel in Discord → Copy Channel ID" value={typed}
          onChange={(e) => setTyped(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter') commit(); }} />
      )}
    </div>
  );
}

/** When rare awards (haikus, pangrams…) show "100% of all pangrams" on stage. Applies right away. */
function RareShares({ rule, onChange }: { rule: RareRule; onChange: (r: RareRule) => void }) {
  return (
    <>
      <LabeledRow label="Share of total on rare awards">
        <select value={rule.mode} title={'Rare awards like Accidental Poet or Nice. have small totals, so "100% of all pangrams" can mean just one. Other awards always show their share. Applies right away.'}
          onChange={(e) => onChange({ ...rule, mode: e.target.value as RareMode })}>
          {(Object.keys(RARE_MODE_TITLES) as RareMode[]).map((mode) => <option key={mode} value={mode}>{RARE_MODE_TITLES[mode]}</option>)}
        </select>
      </LabeledRow>
      {rule.mode === 'atLeast' && (
        <LabeledRow label={`Total of at least ${rule.minimum}`}>
          <Stepper value={rule.minimum} min={2} max={1000} onChange={(minimum) => onChange({ ...rule, minimum })} />
        </LabeledRow>
      )}
    </>
  );
}

/** Settings → Music: a song, a preview, and a volume for each part of the show. App-wide, applies right away. */
function MusicSettings() {
  const music = useMusic();
  const [error, setError] = useState<string | null>(null);
  const choose = async (section: MusicSection) => {
    const file = await api.music.pickFile();
    if (!file) return;
    try {
      changeMusic((m) => m.importSong(file, section));
      setError(null);
    } catch (e) { setError(`Couldn't add that song: ${errorText(e)}`); }
  };
  return (
    <Section title="4  Music" footer="Songs are copied into the app, so they keep working if you move the originals. They loop, crossfade when the stage changes, and a part with no song is silent. Every server's show uses the same music. MP3, M4A, and WAV play on Windows.">
      {MUSIC_SECTIONS.map((section) => {
        const track = music.settings.tracks[section];
        const previewing = music.previewing === section;
        const volume = sectionVolume(music.settings, section);
        return (
          <div key={section} className="music-row">
            <div className="button-row">
              <div className="grow">
                <div className="strong">{MUSIC_SECTION_TITLES[section]}</div>
                <div className="caption">{MUSIC_HINTS[section]}</div>
              </div>
              {track && (
                <>
                  <button className="button small" title="Preview the song here, at this part's volume"
                    onClick={() => changeMusic((m) => (previewing ? m.stopPreview() : m.preview(section)))}>{previewing ? '⏹ Stop' : '▶ Play'}</button>
                  <button className="button small danger-text" onClick={() => changeMusic((m) => m.clear(section))}>Clear</button>
                </>
              )}
              <button className="button small" onClick={() => choose(section)}>{track ? 'Replace…' : 'Choose…'}</button>
            </div>
            <div className={track ? '' : 'secondary'}>{track ? `🎵 ${track.title}` : '🔈 No song: silence'}</div>
            <div className={`button-row ${track ? '' : 'disabled'}`}>
              <span className="secondary">🔈</span>
              <input type="range" min={0} max={1} step={0.01} value={volume} disabled={!track} aria-label={`${MUSIC_SECTION_TITLES[section]} volume`}
                onChange={(e) => changeMusic((m) => m.setVolume(Number(e.target.value), section))} />
              <span className="secondary">🔊</span>
              <span className="percent">{Math.round(volume * 100)}%</span>
            </div>
          </div>
        );
      })}
      {error && <p className="caption danger-text">{error}</p>}
    </Section>
  );
}

/** When each part's song plays, for the host page. */
const MUSIC_HINTS: Record<MusicSection, string> = {
  grid: 'The grid, and an award before its voting opens',
  voting: 'While voting is open on an award',
  reveal: 'From the drumroll through the winner and full chart; starts from the top each time',
  standBy: 'Starting soon, before the show, and while Please stand by is up',
  finale: 'The haikus and the prediction scoreboard at the end',
};

// MARK: Pieces

function Section({ title, badge, footer, children }: {
  title?: string; badge?: React.ReactNode; footer?: string | string[]; children: React.ReactNode;
}) {
  return (
    <section className="host-section">
      {title && <h3 className="section-title host-section-title">{title}{badge}</h3>}
      <div className="card host-card">{children}</div>
      {footer && (Array.isArray(footer) ? footer : [footer]).map((f) => <p key={f} className="caption host-footer">{f}</p>)}
    </section>
  );
}

function LabeledRow({ label, children }: { label: React.ReactNode; children: React.ReactNode }) {
  return (
    <div className="labeled-row">
      <span className="labeled-label">{label}</span>
      <span className="labeled-value">{children}</span>
    </div>
  );
}

/** A whole number saved when you press Enter or leave the field. Blank is null. */
function NumberField({ value, placeholder, title, onCommit }: {
  value: number | null; placeholder: string; title?: string; onCommit: (n: number | null) => void;
}) {
  const [text, setText] = useState(value === null ? '' : String(value));
  useEffect(() => setText(value === null ? '' : String(value)), [value]);
  const commit = () => {
    const n = text.replace(/[,\s]/g, '');
    const parsed = n === '' ? null : Number.parseInt(n, 10);
    if (parsed !== null && Number.isNaN(parsed)) { setText(value === null ? '' : String(value)); return; }
    if (parsed !== value) onCommit(parsed);
  };
  return (
    <input className="text-field number-field" inputMode="numeric" placeholder={placeholder} title={title} value={text}
      onChange={(e) => setText(e.target.value)} onBlur={commit} onKeyDown={(e) => { if (e.key === 'Enter') commit(); }} />
  );
}

function Stepper({ value, min, max, onChange }: { value: number; min: number; max: number; onChange: (n: number) => void }) {
  return (
    <span className="stepper">
      <button disabled={value <= min} onClick={() => onChange(Math.max(min, value - 1))} aria-label="Less">−</button>
      <button disabled={value >= max} onClick={() => onChange(Math.min(max, value + 1))} aria-label="More">+</button>
    </span>
  );
}
