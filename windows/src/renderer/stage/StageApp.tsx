// The streamable awards show: a fixed 1920×1080 dark stage, scaled to fit whatever size the window is.
// Space or → reveals or moves on, ← steps back through the finale, Esc goes back to the grid, M mutes the music,
// F11 toggles full screen. Ported from StageView.swift; the show itself runs in the results worker.
import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { createRoot } from 'react-dom/client';
import type { RecapAPI } from '../../main/preload';
import type { UserInfo } from '../../core/results';
import type { ShowAction } from '../../main/showHost';
import type { Entry, Haiku } from '../../core/types';
import type { Score } from '../../core/awardShow';
import { initials } from '../../core/awardShow';
import type { Person } from '../../core/showTile';
import {
  type AwardView, type ColumnView, type RevealRowView, type ShowSnapshot, type StatView, type TileView, namesList,
} from '../../core/showSnapshot';
import { formatValue } from '../../core/text';

declare global {
  interface Window { recap: RecapAPI }
}
const api = window.recap;

export const STAGE_WIDTH = 1920;
export const STAGE_HEIGHT = 1080;

const guildID = new URLSearchParams(location.search).get('guildID') ?? '';
const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)').matches;

/** Who's who for the avatar circles. */
let users = new Map<string, UserInfo>();

function StageApp() {
  const [show, setShow] = useState<ShowSnapshot | null>(null);
  const [serverName, setServerName] = useState('Server');
  const [, setUsersLoaded] = useState(0);
  const [scale, setScale] = useState(1);
  const showRef = useRef(show);
  showRef.current = show;

  useEffect(() => {
    api.show('show:stageInfo', guildID).then((info: { guildName: string; users: UserInfo[] }) => {
      users = new Map(info.users.map((u) => [u.id, u]));
      setServerName(info.guildName);
      setUsersLoaded((n) => n + 1);
    }, () => {});
    api.show('show:get', guildID).then(setShow, () => {});
    return api.onShowChanged(({ guildID: id, snapshot }) => { if (id === guildID) setShow(snapshot as ShowSnapshot | null); });
  }, []);

  useEffect(() => { document.title = `${serverName} · Stage`; }, [serverName]);

  useLayoutEffect(() => {
    const fit = () => setScale(Math.min(innerWidth / STAGE_WIDTH, innerHeight / STAGE_HEIGHT));
    fit();
    addEventListener('resize', fit);
    return () => removeEventListener('resize', fit);
  }, []);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.target instanceof HTMLInputElement) return;
      switch (e.key) {
        case ' ': case 'ArrowRight': e.preventDefault(); update({ kind: 'advance' }); break;
        case 'ArrowLeft': e.preventDefault(); update({ kind: 'previous' }); break;
        case 'Escape': e.preventDefault(); update({ kind: 'backToGrid' }); break;
        case 'm': case 'M': if (!e.ctrlKey && !e.altKey && !e.metaKey) api.music.toggleMute(); break;
        case 'F11': e.preventDefault(); api.toggleFullScreen(); break;
      }
    };
    addEventListener('keydown', onKey);
    return () => removeEventListener('keydown', onKey);
  }, []);

  /** Stage keys and clicks don't move the show on behind "Please stand by"; the host takes it down first. */
  function update(action: ShowAction) {
    if (!showRef.current || showRef.current.standingBy) return;
    api.show('show:update', guildID, action).then((r: { snapshot: ShowSnapshot | null }) => setShow(r.snapshot), () => {});
  }

  return (
    <div className="viewport">
      <div className="stage" style={{ transform: `translate(-50%, -50%) scale(${scale})` }}>
        <StageContent show={show} serverName={serverName} update={update} />
      </div>
    </div>
  );
}

type Update = (action: ShowAction) => void;

function StageContent({ show, serverName, update }: { show: ShowSnapshot | null; serverName: string; update: Update }) {
  let key: string;
  let screen: React.ReactNode;
  if (show?.standingBy) {
    key = 'standBy';
    screen = (
      <div className="center-screen">
        <div className="emoji" style={{ fontSize: 176 }}>📺</div>
        <div style={{ fontSize: 96, fontWeight: 800 }}>Please stand by</div>
        <div className="dim6" style={{ fontSize: 40 }}>{serverName} Awards will be right back</div>
      </div>
    );
  } else if (!show) {
    key = 'soon';
    screen = (
      <div className="center-screen">
        <div className="emoji" style={{ fontSize: 176 }}>🏆</div>
        <div style={{ fontSize: 80, fontWeight: 700 }}>{serverName} Awards</div>
        <div className="dim6" style={{ fontSize: 40 }}>Starting soon</div>
      </div>
    );
  } else {
    const s = show.screen;
    switch (s.kind) {
      case 'grid':
        key = 'grid';
        screen = <StageGrid show={show} serverName={serverName} update={update} />;
        break;
      case 'award': {
        const award = show.award;
        key = `award-${s.id}${award?.chart ? '-chart' : ''}`;
        screen = !award ? null : award.chart
          ? <StageChart award={award} update={update} />
          : <StageAward key={s.id} award={award} show={show} update={update} />;
        break;
      }
      case 'haiku':
        key = `haiku-${s.index}`;
        screen = show.currentHaiku ? <StageHaiku haiku={show.currentHaiku.haiku} number={show.currentHaiku.number} of={show.finaleCount} /> : null;
        break;
      case 'scoreboard':
        key = 'scoreboard';
        screen = show.isWrapScreen ? <StageWrap serverName={serverName} /> : <StageScoreboard scores={show.scoreboard} />;
        break;
    }
  }
  return (
    <>
      <div className="stage-background" />
      <div key={key} className="screen">{screen}</div>
    </>
  );
}

// MARK: Grid

/** Each grid column's accent color on stage, as on the Mac. */
const COLUMN_COLORS: Record<string, string> = {
  volumeAndTiming: '#0a84ff', crowdFavorites: '#ff9f0a', style: '#bf5af2', accidental: '#ff375f', pairs: '#ff453a',
  leastOfUs: '#98989d', houseRules: '#30d158', afterHours: '#5e5ce6', serverMosts: '#ffd60a', other: '#40c8e0',
};
const YELLOW = '#ffd60a';
const CYAN = '#64d2ff';
const GREEN = '#30d158';

function StageGrid({ show, serverName, update }: { show: ShowSnapshot; serverName: string; update: Update }) {
  const [menu, setMenu] = useState<{ x: number; y: number; id: string } | null>(null);
  return (
    <div className="grid-screen" onClick={() => setMenu(null)}>
      <div className="grid-title">
        <div style={{ fontSize: 56, fontWeight: 800 }}>🏆 {serverName} Awards</div>
        <div className="dim6" style={{ fontSize: 26, fontWeight: 500 }}>{show.progress}</div>
      </div>
      <div className="grid-columns">
        {show.columns.map((column) => <GridColumnView key={column.key} column={column} update={update}
          onMenu={(x, y, id) => setMenu({ x, y, id })} />)}
      </div>
      {menu && (
        <div className="context-menu" style={{ left: menu.x, top: menu.y }} onClick={(e) => e.stopPropagation()}>
          <button onClick={() => { update({ kind: 'runAgain', id: menu.id }); setMenu(null); }}>Run Again</button>
        </div>
      )}
    </div>
  );
}

function GridColumnView({ column, update, onMenu }: { column: ColumnView; update: Update; onMenu: (x: number, y: number, id: string) => void }) {
  const color = COLUMN_COLORS[column.key] ?? COLUMN_COLORS.other;
  return (
    <div className="grid-column" style={{ '--color': color } as React.CSSProperties}>
      <div className="column-title">{column.title}</div>
      {column.tiles.map((tile) => (
        <div key={tile.id} className={`tile ${tile.state} ${tile.state === 'revealed' && (tile.layout === 'split' || tile.layout === 'sweep') ? 'natural' : ''}`}
          onClick={() => update({ kind: 'select', id: tile.id })}
          onContextMenu={(e) => {
            e.preventDefault();
            if (tile.state === 'notRun') return;
            // The menu sits in stage points, so it goes where it was clicked at any window size.
            const stage = (e.currentTarget.closest('.stage') as HTMLElement).getBoundingClientRect();
            const scale = stage.width / STAGE_WIDTH;
            onMenu((e.clientX - stage.left) / scale, (e.clientY - stage.top) / scale, tile.id);
          }}>
          {tile.state === 'revealed' ? <RevealedTile tile={tile} /> : (
            <>
              <div className="emoji tile-emoji" style={{ fontSize: 46, lineHeight: 1.1 }}>{tile.emoji}</div>
              <div className="tile-name">{tile.name}</div>
            </>
          )}
        </div>
      ))}
    </div>
  );
}

function RevealedTile({ tile }: { tile: TileView }) {
  let winners: React.ReactNode;
  switch (tile.layout) {
    case 'counts': winners = <WinnerNames entries={tile.everyWinner} />; break;
    case 'rates': winners = <WinnerNames entries={tile.everyWinner} stat={tile.rateWinners[0]?.valueText} />; break;
    case 'split':
      winners = (
        <div className="side-rows">
          {tile.sideLines.map((line) => (
            <div key={line.side} className="side-row">
              <span className="side-icon" style={{ color: sideColor(line.side) }}>{sideIcon(line.side)}</span>
              <AvatarStack people={line.winners.map(faceOf)} size={20} />
              <span className="side-names">{namesList(line.winners)}</span>
              <span className="side-stat" style={{ color: sideColor(line.side) }}>{line.stat}</span>
            </div>
          ))}
        </div>
      );
      break;
    case 'sweep':
      winners = (
        <>
          <WinnerNames entries={tile.winners} />
          <div className="sweep-stats">
            <span style={{ color: YELLOW }}>Σ {formatValue(tile.winners[0]?.value ?? 0)}</span>
            <span style={{ color: CYAN }}>÷ {tile.rateWinners[0]?.valueText}</span>
          </div>
        </>
      );
      break;
  }
  return (
    <>
      <div className="tile-small-name">{tile.name}</div>
      {winners}
      <div className="tile-guessers" style={{ color: tile.correctGuessers.length ? GREEN : 'rgba(255,255,255,0.5)' }}>{tile.guessersLine}</div>
    </>
  );
}

/** Faces beside the names, not above, so a full column's short tiles keep their size. `stat` is a per-message rate. */
function WinnerNames({ entries, stat }: { entries: Entry[]; stat?: string }) {
  return (
    <div className="winner-names">
      <AvatarStack people={entries.map(faceOf)} size={26} />
      <span className="winner-names-text">{namesList(entries)}</span>
      {stat && <span style={{ fontSize: 13, fontWeight: 600, color: 'rgba(255,214,10,0.85)' }}>{stat}</span>}
    </div>
  );
}

// MARK: Award

/** The reveal's beats: a dimmed drumroll, the winners, the runners-up one by one, then who called it. */
type Phase = { kind: 'drumroll' } | { kind: 'winners' } | { kind: 'runnersUp'; count: number } | { kind: 'guessers' };

const CONFETTI_SECONDS = 4;

function StageAward({ award, show, update }: { award: AwardView; show: ShowSnapshot; update: Update }) {
  const tile = award.tile;
  // An award that's already revealed when it comes on screen starts fully shown.
  const [phase, setPhase] = useState<Phase>(tile.state === 'revealed' ? { kind: 'guessers' } : { kind: 'drumroll' });
  const [confetti, setConfetti] = useState<number | null>(null);
  const lastState = useRef(tile.state);
  const [revealRun, setRevealRun] = useState(0);

  const layout = tile.layout;
  const twoSided = layout === 'split' || layout === 'sweep';
  const quotesExamples = !twoSided && award.soloWinners.length <= 2 && award.soloWinners.some((w) => w.example);
  const runnerUpSteps = twoSided ? Math.max(award.countSideRunnersUp.length, award.rateSideRunnersUp.length) : award.soloRunnersUp.length;

  useEffect(() => {
    const old = lastState.current;
    lastState.current = tile.state;
    if (tile.state !== 'revealed') { setPhase({ kind: 'drumroll' }); setConfetti(null); }
    if (tile.state !== old && (tile.state !== 'revealed' || old === 'predicting')) setRevealRun((n) => n + 1);
  }, [tile.state]);

  // Plays the reveal's beats in order. Leaving the screen or running the award again cancels it.
  useEffect(() => {
    if (tile.state !== 'revealed' || phase.kind !== 'drumroll') return;
    let cancelled = false;
    const timers: number[] = [];
    const at = (seconds: number, work: () => void) => { timers.push(window.setTimeout(() => { if (!cancelled) work(); }, seconds * 1000)); };
    if (reduceMotion) {
      at(1.3, () => setPhase({ kind: 'guessers' }));
    } else {
      let t = 1.3;
      at(t, () => { setPhase({ kind: 'winners' }); setConfetti(performance.now()); });
      t += 0.9;
      for (let i = 0; i < runnerUpSteps; i++) {
        const count = i + 1;
        at(t, () => setPhase({ kind: 'runnersUp', count }));
        t += 0.3;
      }
      t += 0.3;
      at(t, () => setPhase({ kind: 'guessers' }));
      at(1.3 + CONFETTI_SECONDS, () => setConfetti(null));
    }
    return () => { cancelled = true; timers.forEach(clearTimeout); };
  }, [revealRun]);

  const revealed = tile.state === 'revealed';
  const shownRunnersUp = phase.kind === 'guessers' ? Infinity : phase.kind === 'runnersUp' ? phase.count : 0;
  const showGuessers = phase.kind === 'guessers';
  // A per-message reveal, or one quoting a message, is tall, so its header is smaller once it's revealed.
  const compact = (layout !== 'counts' || quotesExamples) && revealed;

  return (
    <div className="award-screen">
      <div className="award-header" style={{ gap: compact ? 10 : 14 }}>
        <div className="emoji" style={{ fontSize: compact ? 96 : 136, lineHeight: 1.05 }}>{tile.emoji}</div>
        <div style={{ fontSize: compact ? 64 : 76, fontWeight: 800, textAlign: 'center', lineHeight: 1.1 }}>{tile.name}</div>
        <div className="dim7" style={{ fontSize: compact ? 30 : 36 }}>{tile.goesTo}</div>
        {award.scoringLabel && <div className="scoring-label">{award.scoringLabel}</div>}
      </div>
      <div className="award-middle">
        {!revealed
          ? <Predictions show={show} tile={tile} />
          : phase.kind !== 'drumroll' && (
            <div className="reveal-in">
              {layout === 'split' ? <SplitReveal award={award} shown={shownRunnersUp} showGuessers={showGuessers} />
                : layout === 'sweep' ? <SweepReveal award={award} shown={shownRunnersUp} showGuessers={showGuessers} />
                : <SoloReveal award={award} shown={shownRunnersUp} showGuessers={showGuessers} quotesExamples={quotesExamples} />}
            </div>
          )}
      </div>
      <div className="award-footer">
        <button className="stage-button" onClick={() => update({ kind: 'backToGrid' })}>◀︎ Back to grid</button>
        <span className="spacer" />
        {tile.state === 'predicting' && (
          <button className="stage-button" disabled={show.isRevealing} onClick={() => update({ kind: 'reveal' })}>
            {show.isRevealing ? 'Revealing…' : <>Reveal ✦ <span className="key">Space</span></>}
          </button>
        )}
      </div>
      {revealed && phase.kind === 'drumroll' && (
        <div className="drumroll"><div className={reduceMotion ? '' : 'pulse'}>And it goes to…</div></div>
      )}
      {confetti !== null && !reduceMotion && <Confetti start={confetti} />}
    </div>
  );
}

function Predictions({ show, tile }: { show: ShowSnapshot; tile: TileView }) {
  const v = show.voting;
  if (!v.isVotingOpen) {
    return (
      <div className="predictions">
        <div style={{ fontSize: 56, fontWeight: 700 }}>{v.isVotingStopped ? 'Voting is closed for now' : 'Voting opens soon'}</div>
        <div className="dim6" style={{ fontSize: 36 }}>{v.guessMode === 'number' ? 'Get ready to guess a number' : 'Get ready to call the winner'}</div>
        <VotesIn show={show} />
      </div>
    );
  }
  return (
    <div className="predictions">
      {v.isVotingRestarted && <div className="restarted-pill">↻ Voting is open again: fresh start, post your guess!</div>}
      {v.guessMode === 'number' ? (
        <>
          <div className="number-round">🔢 Number round</div>
          <div style={{ fontSize: 48, fontWeight: 600, textAlign: 'center', maxWidth: 1600 }}>{tile.numberAnswer?.question ?? "Guess the winner's number!"}</div>
          <div className="dim7" style={{ fontSize: 30 }}>Post a number. The closest three guesses score 3, 2, and 1.</div>
          <div className="dim6" style={{ fontSize: 32 }}>
            {v.numberGuessCount === 0 ? 'Waiting for guesses…' : `${v.numberGuessCount} ${v.numberGuessCount === 1 ? 'guess' : 'guesses'} in`}
          </div>
        </>
      ) : (
        <>
          <div style={{ fontSize: 44, fontWeight: 600 }}>Who's taking it home? Post your prediction!</div>
          {v.tally ? (
            <>
              <div className="row-center" style={{ gap: 24 }}>
                <AvatarStack people={v.tally.leaders.map(personFace)} size={76} />
                <span style={{ fontSize: 56, fontWeight: 700, color: YELLOW }}>Leading: {namesList(v.tally.leaders.map((p) => ({ label: p.name })))}</span>
              </div>
              <div className="dim7" style={{ fontSize: 32 }}>
                {v.tally.votes} {v.tally.votes === 1 ? 'vote' : 'votes'}{v.tally.leaders.length > 1 ? ' each' : ''} · {v.tally.total} {v.tally.total === 1 ? 'prediction' : 'predictions'} in
              </div>
            </>
          ) : <div className="dim6" style={{ fontSize: 36 }}>Waiting for predictions…</div>}
        </>
      )}
      <VotesIn show={show} />
    </div>
  );
}

/** Everyone whose vote landed, newest last, so voters can spot theirs. Older names give way to "+N more". */
function VotesIn({ show }: { show: ShowSnapshot }) {
  const { shown, earlier } = show.voting.votesIn;
  if (shown.length === 0) return null;
  return (
    <div className="votes-in">
      <div className="caps-label">{show.voting.guessMode === 'number' ? 'Guesses in' : 'Votes in'}</div>
      <div className="flow">
        {earlier > 0 && <span className="dim6" style={{ fontSize: 24, fontWeight: 600, padding: '6px 16px' }}>+{earlier} more</span>}
        {shown.map((voter) => (
          <span key={voter.id} className="voter-pill">
            <AvatarCircle userID={voter.id} name={voter.name} colorID={voter.id} size={34} />
            <span className="ellipsis" style={{ maxWidth: 260 }}>✓ {voter.name}</span>
          </span>
        ))}
      </div>
    </div>
  );
}

function SoloReveal({ award, shown, showGuessers, quotesExamples }: { award: AwardView; shown: number; showGuessers: boolean; quotesExamples: boolean }) {
  const winners = award.soloWinners;
  const mentioners = award.mentioners;
  // A big rate and the mentioners row don't both fit at full size.
  const tight = award.tile.layout === 'rates' && mentioners.length > 0;
  // Extras (a quoted message, who pinged them) go beside a lone winner; with two, each quote sits under its winner.
  const beside = winners.length === 1 && (!!winners[0].example || mentioners.length > 0) && !winners[0].liked;
  return (
    <div className="solo-reveal">
      <div className="winners-row" style={{ alignItems: beside ? 'center' : 'flex-start' }}>
        {winners.map((row) => {
          if (row.liked) {
            return <StageLikedMessage key={row.entry.id} row={row} countLabel={award.likeCountLabels[row.liked.id] ?? ''} isShared={winners.length > 1} />;
          }
          const example = winners.length <= 2 ? row.example : undefined;
          const size = winners.length === 1 ? (tight ? 150 : !example || beside ? 200 : 120)
            : winners.length === 2 ? (!example || beside ? 180 : 110) : 140;
          const person = <StagePerson row={row} size={size} nameSize={tight ? 40 : 48} highlight />;
          if (beside) {
            return (
              <div key={row.entry.id} className="row-center" style={{ gap: 48 }}>
                {person}
                <div className="stack-left" style={{ gap: 24 }}>
                  {example && <ExampleQuote example={example} isShared={false} isBeside />}
                  {mentioners.length > 0 && <Mentioners entries={mentioners} />}
                </div>
              </div>
            );
          }
          return (
            <div key={row.entry.id} className="stack-center" style={{ gap: 16 }}>
              {person}
              {example && <ExampleQuote example={example} isShared={winners.length > 1} />}
            </div>
          );
        })}
      </div>
      {!beside && mentioners.length > 0 && <Mentioners entries={mentioners} />}
      {award.soloRunnersUp.length > 0 && (
        <div className="runners-up">
          {award.soloRunnersUp.map((row, index) => (
            <div key={row.entry.id} className={`entrance ${index < shown ? 'shown' : ''}`}>
              {row.liked
                ? <StageLikedRunnerUp row={row} countLabel={award.likeCountLabels[row.liked.id] ?? ''} />
                : <StagePerson row={row} size={tight || quotesExamples ? 64 : 90} nameSize={24} highlight={false} />}
            </div>
          ))}
        </div>
      )}
      <GuessersRow tile={award.tile} shown={showGuessers} />
    </div>
  );
}

/** Both mode, different winners: the big spot on the left, the other side on the right, each with two runners-up. */
function SplitReveal({ award, shown, showGuessers }: { award: AwardView; shown: number; showGuessers: boolean }) {
  const tile = award.tile;
  const column = (side: 'overall' | 'perMessage', prominent: boolean) => side === 'overall'
    ? <SideColumn key={side} side={side} winners={tile.winners} stat={award.countStat!} runnersUp={award.countSideRunnersUp} shown={shown} prominent={prominent} />
    : <SideColumn key={side} side={side} winners={tile.rateWinners.map((r) => r.entry)} stat={award.rateStat!} runnersUp={award.rateSideRunnersUp} shown={shown} prominent={prominent} />;
  return (
    <div className="stack-center" style={{ gap: 24 }}>
      <div className="split">
        {column(tile.sides[0], true)}
        <div className="divider" style={{ height: 500 }} />
        {column(tile.sides[1], !tile.perMessageLeads)}
      </div>
      <GuessersRow tile={tile} shown={showGuessers} />
    </div>
  );
}

/** Both mode, the same winner both ways: them once, a "Sweeps both!" badge, both stats, and each side's runners-up. */
function SweepReveal({ award, shown, showGuessers }: { award: AwardView; shown: number; showGuessers: boolean }) {
  const tile = award.tile;
  return (
    <div className="stack-center" style={{ gap: 22 }}>
      <div className="stack-center" style={{ gap: 14 }}>
        <WinnerFaces winners={tile.winners} size={180} nameSize={56} />
        <div className="sweeps-pill">Sweeps both!</div>
        <div className="split" style={{ alignItems: 'flex-start' }}>
          <div className="stack-center" style={{ gap: 12, width: 440 }}>
            <SidePill side="overall" size={18} />
            <StatBlock stat={award.countStat!} color={YELLOW} bigSize={56} />
          </div>
          <div className="divider" style={{ height: 190 }} />
          <div className="stack-center" style={{ gap: 12, width: 440 }}>
            <SidePill side="perMessage" size={18} />
            <StatBlock stat={award.rateStat!} color={CYAN} bigSize={56} />
          </div>
        </div>
      </div>
      <div className="row-center" style={{ gap: 80, alignItems: 'flex-start' }}>
        {award.countSideRunnersUp.length > 0 && (
          <div className="stack-center" style={{ gap: 10 }}>
            <div className="caps-label" style={{ fontSize: 16, opacity: 0.9 }}>Runners-up · most overall</div>
            <SmallRunnersUp entries={award.countSideRunnersUp} shown={shown} />
          </div>
        )}
        {award.rateSideRunnersUp.length > 0 && (
          <div className="stack-center" style={{ gap: 10 }}>
            <div className="caps-label" style={{ fontSize: 16, opacity: 0.9 }}>Runners-up · per message</div>
            <SmallRunnersUp entries={award.rateSideRunnersUp} shown={shown} />
          </div>
        )}
      </div>
      <GuessersRow tile={tile} shown={showGuessers} />
    </div>
  );
}

const sideIcon = (side: 'overall' | 'perMessage') => (side === 'overall' ? 'Σ' : '÷');
const sideColor = (side: 'overall' | 'perMessage') => (side === 'overall' ? YELLOW : CYAN);
const sideTitle = (side: 'overall' | 'perMessage') => (side === 'overall' ? 'Most overall' : 'Per message');

/** "Σ MOST OVERALL" or "÷ PER MESSAGE" in its side's color. */
function SidePill({ side, size = 22 }: { side: 'overall' | 'perMessage'; size?: number }) {
  const color = sideColor(side);
  return (
    <span className="side-pill" style={{ fontSize: size, color, background: `${color}24`, padding: `${size * 0.3}px ${size * 0.7}px` }}>
      {sideIcon(side)} {sideTitle(side)}
    </span>
  );
}

function SideColumn({ side, winners, stat, runnersUp, shown, prominent }: {
  side: 'overall' | 'perMessage'; winners: Entry[]; stat: StatView; runnersUp: { entry: Entry; text: string }[]; shown: number; prominent: boolean;
}) {
  return (
    <div className="stack-center" style={{ gap: 18, width: 720, opacity: prominent ? 1 : 0.85, paddingTop: prominent ? 0 : 40 }}>
      <SidePill side={side} size={prominent ? 22 : 18} />
      <WinnerFaces winners={winners} size={prominent ? 170 : 120} nameSize={prominent ? 52 : 38} />
      <StatBlock stat={stat} color={sideColor(side)} bigSize={prominent ? 64 : 46} />
      <div style={{ paddingTop: 14 }}><SmallRunnersUp entries={runnersUp} shown={shown} /></div>
    </div>
  );
}

function StatBlock({ stat, color, bigSize = 64 }: { stat: StatView; color: string; bigSize?: number }) {
  return (
    <div className="stat-block">
      <div style={{ fontSize: bigSize, fontWeight: 800, color }} className="rounded">{stat.big}</div>
      {stat.caption && <div style={{ fontSize: bigSize * 0.4, fontWeight: 600, color: 'rgba(255,255,255,0.8)' }}>{stat.caption}</div>}
      {stat.share && <div style={{ fontSize: bigSize * 0.34, fontWeight: 600, color: 'rgba(255,255,255,0.6)', paddingTop: 4 }}>{stat.share}</div>}
      {stat.faint && <div style={{ fontSize: bigSize * 0.28, color: 'rgba(255,255,255,0.38)' }}>{stat.faint}</div>}
    </div>
  );
}

/** The winners' faces with a yellow ring and their names under them. Tied winners sit side by side, smaller. */
function WinnerFaces({ winners, size, nameSize }: { winners: Entry[]; size: number; nameSize: number }) {
  const faceSize = winners.length > 1 ? size * 0.7 : size;
  return (
    <div className="stack-center" style={{ gap: size * 0.09 }}>
      <div className="row-center" style={{ gap: 24 }}>
        {winners.map((w) => (
          <AvatarCircle key={w.id} userID={w.people.length === 1 ? w.people[0] : undefined} name={w.label} colorID={w.id} size={faceSize} ring={YELLOW} ringWidth={6} glow />
        ))}
      </div>
      <div className="ellipsis" style={{ fontSize: nameSize, fontWeight: 800, maxWidth: 700 }}>{namesList(winners)}</div>
    </div>
  );
}

/** Runners-up in a row, each a small face beside their name and stat line. */
function SmallRunnersUp({ entries, shown }: { entries: { entry: Entry; text: string }[]; shown: number }) {
  return (
    <div className="row-center" style={{ gap: 28, alignItems: 'flex-start', opacity: 0.85 }}>
      {entries.map(({ entry, text }, index) => (
        <div key={entry.id} className={`entrance row-center ${index < shown ? 'shown' : ''}`} style={{ gap: 10 }}>
          <AvatarCircle userID={entry.people.length === 1 ? entry.people[0] : undefined} name={entry.label} colorID={entry.id} size={48} ring="rgba(255,255,255,0.3)" ringWidth={2} />
          <div className="stack-left" style={{ maxWidth: 260 }}>
            <span className="ellipsis" style={{ fontSize: 22, fontWeight: 600 }}>{entry.label}</span>
            <span className="ellipsis dim6" style={{ fontSize: 18 }}>{text}</span>
          </div>
        </div>
      ))}
    </div>
  );
}

/** An avatar with a name and the board value under it, then their share of the server's total, if the award has one. */
function StagePerson({ row, size, nameSize, highlight }: { row: RevealRowView; size: number; nameSize: number; highlight: boolean }) {
  const { entry, rate, share } = row;
  return (
    <div className="stack-center" style={{ gap: size * 0.08, maxWidth: highlight ? 520 : 260 }}>
      <AvatarCircle userID={entry.people.length === 1 ? entry.people[0] : undefined} name={entry.label} colorID={entry.id} size={size}
        ring={highlight ? YELLOW : 'rgba(255,255,255,0.3)'} ringWidth={highlight ? 6 : 2} glow={highlight} />
      <div className="ellipsis" style={{ fontSize: nameSize, fontWeight: highlight ? 800 : 600, maxWidth: '100%' }}>{entry.label}</div>
      {rate && highlight
        ? <StatBlock stat={{ big: rate.valueText, caption: rate.captionText, faint: rate.detailText }} color={YELLOW} bigSize={nameSize * 1.6} />
        : <div className="ellipsis dim65" style={{ fontSize: nameSize * 0.6, maxWidth: '100%' }}>
            {rate?.runnerUpText ?? formatValue(entry.value) + (entry.detail ? ` · ${entry.detail}` : '')}
          </div>}
      {share && (
        // Runners-up skip "out of": it's the same total as the winner's, right above them.
        <div className="stack-center" style={{ gap: 2 }}>
          <div className="ellipsis" style={{ fontSize: nameSize * (highlight ? 0.46 : 0.55), fontWeight: 600, color: highlight ? 'rgba(255,214,10,0.85)' : 'rgba(255,255,255,0.6)' }}>{share.percentText}</div>
          {highlight && <div style={{ fontSize: nameSize * 0.32, color: 'rgba(255,255,255,0.38)' }}>{share.outOfText}</div>}
        </div>
      )}
    </div>
  );
}

/** One of a message-award winner's matching messages, quoted: "the quick brown fox…", #general · Mar 4. */
function ExampleQuote({ example, isShared, isBeside = false }: { example: NonNullable<RevealRowView['example']>; isShared: boolean; isBeside?: boolean }) {
  const quoteSize = isShared ? 26 : 32;
  return (
    <div className="quote-box" style={{ alignItems: isBeside ? 'flex-start' : 'center', maxWidth: isShared ? 560 : 1000, textAlign: isBeside ? 'left' : 'center' }}>
      <div className="clamp3" style={{ fontSize: quoteSize, fontWeight: 600 }}>“{truncated(example.text, isShared ? 80 : 130)}”</div>
      <div style={{ fontSize: isShared ? 20 : 24, fontWeight: 500, color: 'rgba(255,255,255,0.55)' }}>{example.channel} · {shortDate(example.date)}</div>
    </div>
  );
}

/** Certified Banger's winning message: the author beside a quote of the message, with its likes and top reaction. */
function StageLikedMessage({ row, countLabel, isShared }: { row: RevealRowView; countLabel: string; isShared: boolean }) {
  const m = row.liked!;
  const quoteSize = isShared ? 30 : 40;
  return (
    <div className="row-center" style={{ gap: isShared ? 28 : 48 }}>
      <div className="stack-center" style={{ gap: 12, width: isShared ? 220 : 340 }}>
        <AvatarCircle userID={m.authorID} name={m.authorName} colorID={m.authorID} size={isShared ? 110 : 160} ring={YELLOW} ringWidth={6} glow />
        <div className="clamp2" style={{ fontSize: isShared ? 32 : 44, fontWeight: 800, textAlign: 'center' }}>{m.authorName}</div>
      </div>
      <div className="stack-left" style={{ gap: 20 }}>
        <div className="liked-quote" style={{ width: isShared ? 560 : 1040 }}>
          <div className={isShared ? 'clamp5' : 'clamp4'} style={{ fontSize: quoteSize, fontWeight: 600 }}>“{m.quote}”</div>
        </div>
        <div className="row-center" style={{ gap: 14, paddingLeft: 12, justifyContent: 'flex-start' }}>
          {m.topReaction && <span className="emoji" style={{ fontSize: isShared ? 36 : 48 }}>{m.topReaction}</span>}
          <span className="rounded" style={{ fontSize: isShared ? 32 : 42, fontWeight: 800, color: YELLOW }}>{countLabel}</span>
        </div>
      </div>
    </div>
  );
}

/** A Certified Banger runner-up: avatar, name, a short quote, and the count. */
function StageLikedRunnerUp({ row, countLabel }: { row: RevealRowView; countLabel: string }) {
  const m = row.liked!;
  return (
    <div className="liked-runner-up">
      <AvatarCircle userID={m.authorID} name={m.authorName} colorID={m.authorID} size={72} ring="rgba(255,255,255,0.3)" ringWidth={2} />
      <div className="stack-left" style={{ gap: 6, minWidth: 0 }}>
        <span className="ellipsis" style={{ fontSize: 26, fontWeight: 600 }}>{m.authorName}</span>
        <span className="clamp2" style={{ fontSize: 22, color: 'rgba(255,255,255,0.8)' }}>“{m.quote}”</span>
        <span className="row-center" style={{ gap: 8, justifyContent: 'flex-start' }}>
          {m.topReaction && <span className="emoji" style={{ fontSize: 24 }}>{m.topReaction}</span>}
          <span className="rounded" style={{ fontSize: 22, fontWeight: 800, color: YELLOW }}>{countLabel}</span>
        </span>
      </div>
    </div>
  );
}

/** Most Wanted's "pinged most by": the people who @mentioned the winner most, each with their count. */
function Mentioners({ entries }: { entries: Entry[] }) {
  return (
    <div className="stack-center" style={{ gap: 12 }}>
      <div className="caps-label">Pinged most by</div>
      <div className="row-center" style={{ gap: 20 }}>
        {entries.map((e) => (
          <span key={e.id} className="mentioner">
            <AvatarCircle userID={e.people[0]} name={e.label} colorID={e.id} size={52} />
            <span className="ellipsis" style={{ fontSize: 28, fontWeight: 600, maxWidth: 380 }}>{e.label}</span>
            <span className="rounded" style={{ fontSize: 28, fontWeight: 800, color: YELLOW }}>{formatValue(e.value)}</span>
          </span>
        ))}
      </div>
    </div>
  );
}

function GuessersRow({ tile, shown }: { tile: TileView; shown: boolean }) {
  const className = `guessers ${shown ? 'shown' : ''}`;
  if (tile.guessMode === 'number') {
    const scores = tile.numberScores;
    return (
      <div className={className} style={{ gap: 28 }}>
        {tile.numberAnswer && (
          <>
            <div className="stack-center" style={{ gap: 2 }}>
              <div className="caps-label" style={{ fontSize: 18, color: 'rgba(255,255,255,0.55)' }}>The number</div>
              <div className="tabular" style={{ fontSize: 52, fontWeight: 800, color: YELLOW }}>{tile.numberAnswer.text}</div>
            </div>
            <div className="divider" style={{ height: 70 }} />
          </>
        )}
        {scores.length === 0
          ? <span className="dim6" style={{ fontSize: 32, fontWeight: 600 }}>Nobody guessed</span>
          : (
            <>
              {scores.slice(0, 5).map((s) => (
                <span key={s.guesser.id} className="row-center" style={{ gap: 10 }}>
                  <AvatarCircle userID={s.guesser.id} name={s.guesser.name} colorID={s.guesser.id} size={44} />
                  <span className="stack-left" style={{ maxWidth: 200 }}>
                    <span className="ellipsis" style={{ fontSize: 24, fontWeight: 600 }}>{s.guesser.name}</span>
                    <span className="tabular dim65" style={{ fontSize: 20 }}>guessed {formatValue(s.guess)}</span>
                  </span>
                  <span style={{ fontSize: 28, fontWeight: 800, color: GREEN }}>+{s.points}</span>
                </span>
              ))}
              {scores.length > 5 && <span className="dim6" style={{ fontSize: 24, fontWeight: 600 }}>+{scores.length - 5} more</span>}
            </>
          )}
      </div>
    );
  }
  // The faces of the names the line spells out: all of up to three, else the first two.
  const guessers = tile.correctGuessers;
  return (
    <div className={className} style={{ gap: 16 }}>
      <AvatarStack people={guessers.slice(0, guessers.length <= 3 ? 3 : 2).map(personFace)} size={48} />
      <span style={{ fontSize: 32, fontWeight: 600, color: guessers.length ? GREEN : 'rgba(255,255,255,0.6)' }}>{tile.stageGuessersLine}</span>
    </div>
  );
}

/** A one-shot burst of confetti from behind the winners. Each piece flies out, slows, falls and flutters, then the
 *  whole burst fades out by the end. Drawn on a canvas at stage size. */
function Confetti({ start }: { start: number }) {
  const canvas = useRef<HTMLCanvasElement>(null);
  useEffect(() => {
    const ctx = canvas.current?.getContext('2d');
    if (!ctx) return;
    const colors = ['#ffd60a', '#ff375f', '#ff9f0a', '#66d4cf', '#64d2ff', '#bf5af2', '#ffffff'];
    const random = (lo: number, hi: number) => lo + Math.random() * (hi - lo);
    const pieces = Array.from({ length: 160 }, () => ({
      angle: random(-Math.PI * 0.85, -Math.PI * 0.15), speed: random(900, 2200), spin: random(-8, 8), flutter: random(4, 12),
      w: random(10, 20), h: random(6, 11), color: colors[Math.floor(Math.random() * colors.length)],
    }));
    // Air drag and gravity, in stage points per second.
    const drag = 1.6;
    const gravity = 900;
    let frame = 0;
    const draw = () => {
      const time = (performance.now() - start) / 1000;
      ctx.clearRect(0, 0, STAGE_WIDTH, STAGE_HEIGHT);
      if (time >= CONFETTI_SECONDS) return;
      const ox = STAGE_WIDTH / 2;
      const oy = STAGE_HEIGHT * 0.55;
      // Linear drag: the burst slows quickly, then settles into a steady fall.
      const slowed = (1 - Math.exp(-drag * time)) / drag;
      const fall = (gravity / drag) * (time - slowed);
      ctx.globalAlpha = Math.min(1, (CONFETTI_SECONDS - time) / 1.2);
      for (const p of pieces) {
        ctx.save();
        ctx.translate(ox + Math.cos(p.angle) * p.speed * slowed, oy + Math.sin(p.angle) * p.speed * slowed + fall);
        ctx.rotate(p.spin * time);
        ctx.scale(Math.cos(p.flutter * time), 1);
        ctx.fillStyle = p.color;
        ctx.fillRect(-p.w / 2, -p.h / 2, p.w, p.h);
        ctx.restore();
      }
      frame = requestAnimationFrame(draw);
    };
    frame = requestAnimationFrame(draw);
    return () => cancelAnimationFrame(frame);
  }, [start]);
  return <canvas ref={canvas} className="confetti" width={STAGE_WIDTH} height={STAGE_HEIGHT} />;
}

// MARK: Full chart

/** A revealed award's whole board as horizontal bars, winners in yellow. Rows shrink to fit up to 25 bars. */
function StageChart({ award, update }: { award: AwardView; update: Update }) {
  const chart = award.chart!;
  const tile = award.tile;
  // The bars' area: the stage minus the header and footer.
  const rowHeight = Math.min(64, 760 / Math.max(chart.bars.length, 1));
  const fontSize = Math.max(14, Math.min(30, rowHeight * 0.5));
  return (
    <div className="chart-screen">
      <div className="row-center" style={{ gap: 20, justifyContent: 'flex-start' }}>
        <span className="emoji" style={{ fontSize: 72 }}>{tile.emoji}</span>
        <div className="stack-left" style={{ gap: 4 }}>
          <div style={{ fontSize: 52, fontWeight: 800 }}>{tile.name}</div>
          <div style={{ fontSize: 26, color: 'rgba(255,255,255,0.65)' }}>Full chart · {chart.caption}</div>
        </div>
      </div>
      <div className="chart-bars">
        {chart.bars.map((bar, index) => (
          <div key={bar.id} className="chart-row" style={{ height: rowHeight }}>
            <span className="tabular" style={{ width: 44, textAlign: 'right', fontSize: fontSize * 0.8, fontWeight: 600, color: 'rgba(255,255,255,0.45)' }}>{index + 1}</span>
            <AvatarCircle userID={bar.people.length === 1 ? bar.people[0] : undefined} name={bar.label} colorID={bar.id} size={rowHeight * 0.78} />
            <span className="ellipsis" style={{ width: 340, fontSize, fontWeight: bar.isWinner ? 800 : 500, color: bar.isWinner ? YELLOW : 'rgba(255,255,255,0.9)' }}>{bar.label}</span>
            <span className="chart-track">
              <span className={`chart-bar ${bar.isWinner ? 'winner' : ''}`}
                style={{ width: `max(4px, calc((100% - ${fontSize * 5}px) * ${bar.value / chart.maxValue}))`, height: rowHeight * 0.62 }} />
              <span className="tabular" style={{ fontSize: fontSize * 0.9, fontWeight: 700, color: bar.isWinner ? YELLOW : 'rgba(255,255,255,0.8)', whiteSpace: 'nowrap' }}>{bar.valueText}</span>
            </span>
          </div>
        ))}
      </div>
      <div className="chart-footer">
        <button className="stage-button" onClick={() => update({ kind: 'hideChart' })}>◀︎ Back to winner</button>
        <button className="stage-button" style={{ marginLeft: 24 }} onClick={() => update({ kind: 'backToGrid' })}>Back to grid</button>
        <span className="spacer" />
        {chart.more > 0 && <span style={{ color: 'rgba(255,255,255,0.6)' }}>+{chart.more} more not shown</span>}
      </div>
    </div>
  );
}

// MARK: Finale

function StageHaiku({ haiku, number, of }: { haiku: Haiku; number: number; of: number }) {
  return (
    <div className="center-screen" style={{ gap: 48, padding: 96 }}>
      <div style={{ fontSize: 44, fontWeight: 700, color: '#ff375f' }}>🌸 Accidental Haikus</div>
      <div className="stack-center" style={{ gap: 18 }}>
        {haiku.lines.map((line, i) => <div key={i} className="haiku-line-stage">{line}</div>)}
      </div>
      <div className="row-center" style={{ gap: 18 }}>
        <AvatarCircle userID={haiku.authorID} name={haiku.author} colorID={haiku.authorID} size={64} />
        <span style={{ fontSize: 34, color: 'rgba(255,255,255,0.7)' }}>— {haiku.author} · {haiku.channel} · {longDate(haiku.date)}</span>
      </div>
      <div style={{ fontSize: 24, color: 'rgba(255,255,255,0.4)' }}>{number} / {of}</div>
    </div>
  );
}

/** The finale's closing screen when there's no scoreboard: no picked haikus and nobody voted. */
function StageWrap({ serverName }: { serverName: string }) {
  return (
    <div className="center-screen" style={{ gap: 28, padding: 96 }}>
      <div className="emoji" style={{ fontSize: 176 }}>🎬</div>
      <div style={{ fontSize: 120, fontWeight: 800 }}>That's a wrap!</div>
      <div className="stack-center" style={{ gap: 10 }}>
        <div style={{ fontSize: 44, color: 'rgba(255,255,255,0.7)' }}>Thanks for watching</div>
        <div style={{ fontSize: 52, fontWeight: 700, textAlign: 'center' }}>{serverName} Awards</div>
      </div>
    </div>
  );
}

function StageScoreboard({ scores }: { scores: Score[] }) {
  const columns = scores.length > 8 ? 2 : 1;
  return (
    <div className="scoreboard">
      <div style={{ fontSize: 72, fontWeight: 800 }}>🔮 Prediction Scoreboard</div>
      {scores.length === 0
        ? <div className="dim6" style={{ fontSize: 40, flex: 1, display: 'flex', alignItems: 'center' }}>Nobody made a prediction</div>
        : (
          <div className="score-grid" style={{ gridTemplateColumns: `repeat(${columns}, 1fr)`, maxWidth: columns === 1 ? 1000 : undefined }}>
            {scores.slice(0, columns * 8).map((s) => (
              <div key={s.id} className="score-row" style={{ background: `rgba(255,255,255,${s.rank === 1 ? 0.14 : 0.06})` }}>
                <span className="rounded" style={{ width: 70, textAlign: 'right', fontSize: 40, fontWeight: 800, color: medal(s.rank) }}>{s.rank}</span>
                <AvatarCircle userID={s.id} name={s.name} colorID={s.id} size={64} />
                <span className="ellipsis grow" style={{ fontSize: 38, fontWeight: s.rank === 1 ? 800 : 600 }}>{s.name}</span>
                <span className="tabular" style={{ fontSize: 38, fontWeight: 700 }}>{s.points} {s.points === 1 ? 'pt' : 'pts'}</span>
              </div>
            ))}
          </div>
        )}
    </div>
  );
}

function medal(rank: number) {
  switch (rank) {
    case 1: return YELLOW;
    case 2: return 'rgb(204,204,204)';
    case 3: return '#ff9f0a';
    default: return 'rgba(255,255,255,0.6)';
  }
}

// MARK: Avatars

interface Face { userID?: string; name: string; id: string }
const faceOf = (e: Entry): Face => ({ userID: e.people.length === 1 ? e.people[0] : undefined, name: e.label, id: e.id });
const personFace = (p: Person): Face => ({ userID: p.id, name: p.name, id: p.id });

/** A steady color per person, so the same person looks the same all show. The Mac app's palette and hash. */
const PALETTE = ['#0a84ff', '#bf5af2', '#ff375f', '#ff9f0a', '#40c8e0', '#5e5ce6', '#66d4cf', '#ff453a', '#64d2ff', '#ac8e68'];
function colorFor(id: string) {
  let hash = 0;
  for (const ch of id) hash = (hash * 31 + ch.codePointAt(0)!) & 0xFFFF;
  return PALETTE[hash % PALETTE.length];
}

/** A person's avatar from Discord, over their initials on a steady color that show until it loads (or when they have
 *  none, or for a pair). */
function AvatarCircle({ userID, name, colorID, size, ring, ringWidth = 0, glow = false }: {
  userID?: string; name: string; colorID: string; size: number; ring?: string; ringWidth?: number; glow?: boolean;
}) {
  const [loaded, setLoaded] = useState(false);
  const url = userID ? users.get(userID)?.avatarURL?.replace(/size=\d+/, `size=${size > 64 ? 256 : 128}`) : undefined;
  const color = colorFor(colorID);
  return (
    <span className="avatar-circle" style={{
      width: size, height: size, fontSize: size * 0.38, background: `linear-gradient(180deg, ${color}, ${color}bb)`,
      boxShadow: glow ? '0 0 24px rgba(255,214,10,0.5)' : undefined,
    }}>
      {initials(name)}
      {url && <img src={url} alt="" draggable={false} className={loaded ? 'loaded' : ''} onLoad={() => setLoaded(true)} />}
      {ring && <span className="avatar-ring" style={{ boxShadow: `inset 0 0 0 ${ringWidth}px ${ring}` }} />}
    </span>
  );
}

/** A few avatars side by side, overlapping a little, each ringed so they stay apart. Empty draws nothing. */
function AvatarStack({ people, size }: { people: Face[]; size: number }) {
  if (people.length === 0) return null;
  return (
    <span className="avatar-stack" style={{ marginRight: 0 }}>
      {people.map((face, i) => (
        <span key={face.id} style={{ marginLeft: i === 0 ? 0 : -size * 0.22, display: 'inline-flex' }}>
          <AvatarCircle userID={face.userID} name={face.name} colorID={face.id} size={size} ring="rgba(0,0,0,0.6)" ringWidth={Math.max(1.5, size * 0.05)} />
        </span>
      ))}
    </span>
  );
}

// MARK: Text

/** Long messages stop at `limit` characters with an ellipsis, on one line. */
function truncated(text: string, limit: number): string {
  const flat = text.replace(/\s+/g, ' ').trim();
  const chars = Array.from(flat);
  return chars.length <= limit ? flat : chars.slice(0, limit).join('').trimEnd() + '…';
}

const shortDate = (ms: number) => new Date(ms).toLocaleDateString('en-US', { month: 'short', day: 'numeric' });
const longDate = (ms: number) => new Date(ms).toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });

createRoot(document.getElementById('root')!).render(<StageApp />);
