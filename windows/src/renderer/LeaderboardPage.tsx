import { useEffect, useMemo, useState } from 'react';
import type { Entry, Leaderboard } from '../core/types';
import type { AwardDetails, UserInfo } from '../core/results';
import { type Award, winner } from '../core/awards';
import { countLabel, type LikeRule } from '../core/likes';
import { formatDateTime } from '../core/text';
import { Avatar, Empty, PersonAvatar, api, format } from './shared';

type Order = 'most' | 'least';

interface Props {
  guildID: string;
  board: Leaderboard;
  award?: Award;
  singleMessages?: Leaderboard;
  users: Map<string, UserInfo>;
  likeRule: LikeRule;
  nsfwChannels: Set<string>;
}

/** A ranked bar chart for one stat, plus the full ranked list underneath. */
export function LeaderboardPage({ guildID, board, award, singleMessages, users, likeRule, nsfwChannels }: Props) {
  const [chosenOrder, setChosenOrder] = useState<Order | null>(null);
  const [limit, setLimit] = useState(15);
  const [hidingZeros, setHidingZeros] = useState(false);
  const [details, setDetails] = useState<AwardDetails | null>(null);
  const order: Order = chosenOrder ?? (award && award.pick !== 'most' ? 'least' : 'most');

  useEffect(() => {
    setDetails(null);
    if (!award) return;
    let live = true;
    api.results('details', guildID, award.id).then((d) => { if (live) setDetails(d); }).catch(() => {});
    return () => { live = false; };
  }, [guildID, award?.id, board]);

  const ranked = useMemo(() => {
    const numbered = board.entries.map((entry, i) => ({ rank: i + 1, entry })).filter((x) => !hidingZeros || x.entry.value !== 0);
    return order === 'most' ? numbered : numbered.reverse();
  }, [board, order, hidingZeros]);
  const charted = ranked.slice(0, limit);
  const max = Math.max(...charted.map((x) => x.entry.value), 0);

  return (
    <div className="page">
      {award ? <AwardHeader award={award} board={board} users={users} details={details} likeRule={likeRule} /> : (
        <header className="page-header">
          <h1>{board.title}</h1>
          <p className="secondary">{board.blurb}</p>
        </header>
      )}

      <div className="controls">
        <div className="segmented" role="radiogroup" aria-label="Show">
          {(['most', 'least'] as Order[]).map((o) => (
            <button key={o} role="radio" aria-checked={order === o} className={order === o ? 'on' : ''} onClick={() => setChosenOrder(o)}>
              {o === 'most' ? 'Most' : 'Least'}
            </button>
          ))}
        </div>
        <label className="field inline">
          <span>Top</span>
          <select value={limit} onChange={(e) => setLimit(Number(e.target.value))}>
            {[10, 15, 25, 50].map((n) => <option key={n} value={n}>{n}</option>)}
          </select>
        </label>
        <label className="toggle">
          <input type="checkbox" checked={hidingZeros} onChange={(e) => setHidingZeros(e.target.checked)} /> Hide zeros
        </label>
      </div>

      {ranked.length === 0 ? <Empty icon="📊" title="Nothing here yet" /> : (
        <>
          <div className="chart">
            {charted.map(({ rank, entry }) => (
              <div className="bar-row" key={entry.id}>
                <div className="bar-label" title={entry.label}>{rank}. {entry.label}</div>
                <div className="bar-track">
                  <div className="bar" style={{ width: `${max > 0 ? Math.max((entry.value / max) * 100, entry.value > 0 ? 0.5 : 0) : 0}%` }} />
                  <span className="bar-value">{format(entry.value)}</span>
                </div>
              </div>
            ))}
          </div>
          <h3>Full ranking</h3>
          <div className="list">
            {ranked.map(({ rank, entry }) => <Row key={entry.id} rank={rank} entry={entry} users={users} />)}
          </div>
        </>
      )}

      {details?.matches.map((group) => (
        <div className="list-section" key={group.winner.id}>
          <h3 className="with-avatar">
            <PersonAvatar entry={group.winner} users={users} size={24} />
            {group.winner.label}’s matching messages <span className="secondary count">{group.matches.length}</span>
          </h3>
          <div className="list">
            {group.matches.map((m) => (
              <div className="match" key={m.messageID}>
                {m.text ? <div className="quote">“{m.text}”</div> : <div className="secondary"><i>No text (an attachment or sticker)</i></div>}
                <div className="caption">
                  {nsfwChannels.has(m.channelID) && <span>🔞 not quoted on stage · </span>}
                  {m.channel} · {formatDateTime(m.date)}
                </div>
              </div>
            ))}
          </div>
        </div>
      ))}

      {singleMessages && singleMessages.entries.length > 0 && (
        <div className="list-section">
          <h3>Top single messages</h3>
          <p className="secondary">{singleMessages.blurb}</p>
          <div className="list">
            {singleMessages.entries.slice(0, limit).map((entry, i) => <Row key={entry.id} rank={i + 1} entry={entry} users={users} />)}
          </div>
        </div>
      )}
    </div>
  );
}

function Row({ rank, entry, users }: { rank: number; entry: Entry; users: Map<string, UserInfo> }) {
  return (
    <div className="rank-row">
      <span className="rank">{rank}.</span>
      <PersonAvatar entry={entry} users={users} size={24} />
      <div className="rank-text">
        <div>{entry.label}</div>
        {entry.detail && <div className="caption clamp">{entry.detail}</div>}
      </div>
      <span className="rank-value">{format(entry.value)}</span>
    </div>
  );
}

function AwardHeader({ award, board, users, details, likeRule }: {
  award: Award; board: Leaderboard; users: Map<string, UserInfo>; details: AwardDetails | null; likeRule: LikeRule;
}) {
  const best = winner(award, [board]);
  return (
    <header className="page-header award-header">
      <div className="award-title">
        <span className="award-emoji">{award.emoji}</span>
        <div>
          <h1>{award.name}</h1>
          <p className="goes-to">{award.goesTo}</p>
        </div>
      </div>
      {best ? (
        <>
          <div className="winner">
            <span className="trophy">🏆</span>
            <PersonAvatar entry={best} users={users} size={34} />
            <span>{best.label}{best.detail ? ` · ${best.detail}` : ''} · {format(best.value)}</span>
          </div>
          {details && details.topMentioners.length > 0 && (
            <div className="mentioners">
              <div className="caption strong">Pinged most by</div>
              <div className="chips">
                {details.topMentioners.map((e) => (
                  <span className="chip" key={e.id}>
                    <Avatar user={users.get(e.id)} id={e.id} name={e.label} size={24} />
                    {e.label} <span className="secondary">{format(e.value)}</span>
                  </span>
                ))}
              </div>
            </div>
          )}
          {details?.likedMessages.map((m) => (
            <div className="liked-card" key={m.id}>
              <div className="liked-author">{m.authorName}</div>
              {m.quote && <div className="quote">{m.quote}</div>}
              <div className="caption">{m.topReaction ? `${m.topReaction} · ` : ''}{countLabel(likeRule, m.likes)} · {formatDateTime(m.timestamp)}</div>
            </div>
          ))}
        </>
      ) : <div className="winner secondary">No winner yet</div>}
      <p className="secondary small">{board.title}: {board.blurb}</p>
    </header>
  );
}
