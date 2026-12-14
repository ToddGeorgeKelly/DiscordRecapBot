import { useMemo, useState } from 'react';
import type { ResultsSnapshot, UserInfo } from '../core/results';
import { AFTER_HOURS_AWARDS, ALL_AWARDS, type AwardSettings, COLUMNS, type Override, noun, peopleCount, statusText, visibility } from '../core/awards';
import { DEFAULT_LIKE_EMOJI, LIKE_MODE_TITLES, type LikeMode, type LikeRule, countLabel } from '../core/likes';
import { formatDateTime, standardCompare } from '../core/text';
import { Avatar, Emoji, Empty, api } from './shared';

// MARK: Omitted people

export function OmitPage({ snapshot, onOmitted, onFormer }: {
  snapshot: ResultsSnapshot; onOmitted: (ids: string[]) => void; onFormer: (on: boolean) => void;
}) {
  const [text, setText] = useState('');
  const omitted = new Set(snapshot.omitted);
  const suggestions = useMemo(() => {
    const at = text.lastIndexOf('@');
    if (at < 0) return [];
    const query = text.slice(at + 1).trim().toLowerCase();
    return snapshot.users
      .filter((u) => !u.isBot && !omitted.has(u.id) && (!query || u.name.toLowerCase().includes(query)))
      .sort((a, b) => standardCompare(a.name, b.name))
      .slice(0, 8);
  }, [text, snapshot]);
  const omittedUsers = snapshot.users.filter((u) => omitted.has(u.id)).sort((a, b) => standardCompare(a.name, b.name));
  const omit = (u: UserInfo) => { onOmitted([...snapshot.omitted, u.id]); setText(''); };
  const former = snapshot.formerMemberCount;

  return (
    <div className="page narrow">
      <header className="page-header">
        <h1>Omitted people</h1>
        <p className="secondary">They won't appear in any award, stat, or haiku. Their messages still count toward everyone else's numbers.</p>
      </header>
      <div className="stack">
        <label className={`toggle ${former === null ? 'disabled' : ''}`}>
          <input type="checkbox" disabled={former === null} checked={snapshot.omitsFormerMembers} onChange={(e) => onFormer(e.target.checked)} />
          Omit people no longer in the server
        </label>
        <p className="caption">
          {former === null ? "Rescan New Channels to find out who's still in the server."
            : `Covers anyone who left, was kicked, or was banned: ${former} ${former === 1 ? 'person' : 'people'} right now.`}
        </p>
      </div>
      <input className="text-field" placeholder="Type @ to find someone" value={text} onChange={(e) => setText(e.target.value)}
        onKeyDown={(e) => { if (e.key === 'Enter' && suggestions[0]) omit(suggestions[0]); }} />
      {suggestions.length > 0 && (
        <div className="suggestions">
          {suggestions.map((u) => (
            <button key={u.id} className="suggestion" onClick={() => omit(u)}>
              <Avatar user={u} id={u.id} name={u.name} size={20} /> @{u.name}
            </button>
          ))}
        </div>
      )}
      {omittedUsers.length === 0 ? <p className="secondary">Nobody is omitted.</p> : (
        <div className="chips wrap">
          {omittedUsers.map((u) => (
            <span className="chip tinted" key={u.id}>
              <Avatar user={u} id={u.id} name={u.name} size={20} /> @{u.name}
              <button className="chip-x" aria-label={`Remove ${u.name}`} onClick={() => onOmitted(snapshot.omitted.filter((id) => id !== u.id))}>✕</button>
            </span>
          ))}
        </div>
      )}
    </div>
  );
}

// MARK: Manage awards

export function ManageAwardsPage({ snapshot, onChange }: { snapshot: ResultsSnapshot; onChange: (s: AwardSettings) => void }) {
  const settings = snapshot.awardSettings;
  const boards = [...snapshot.boards, ...snapshot.afterHoursBoards];
  const catalog = [...ALL_AWARDS, ...AFTER_HOURS_AWARDS];
  const setOverride = (id: string, value: Override | null) => {
    const overrides = { ...settings.overrides };
    if (value) overrides[id] = value; else delete overrides[id];
    onChange({ ...settings, overrides });
  };
  return (
    <div className="page form-page">
      <header className="page-header">
        <h1>Manage awards</h1>
        <p className="secondary">Awards with fewer people than the minimum are cut from the sidebar. Awards nobody qualifies for are always cut. Raw Stats still shows every board.</p>
      </header>
      <div className="card">
        <div className="form-row">
          <span>Minimum people per award: <b>{settings.minimumPeople}</b></span>
          <span className="stepper">
            <button onClick={() => onChange({ ...settings, minimumPeople: Math.max(1, settings.minimumPeople - 1) })} aria-label="Fewer">−</button>
            <button onClick={() => onChange({ ...settings, minimumPeople: Math.min(100, settings.minimumPeople + 1) })} aria-label="More">+</button>
          </span>
        </div>
      </div>
      {COLUMNS.map((column) => {
        const awards = column.awardIDs.map((id) => catalog.find((a) => a.id === id)!).filter(Boolean);
        return (
          <section key={column.id}>
            <h3 className="section-title">{column.title}</h3>
            <div className="card">
              {awards.map((award) => {
                const count = peopleCount(award, boards);
                const v = visibility(award, boards, settings);
                const status = v.kind === 'shown' || v.kind === 'hiddenByHost'
                  ? `${count} ${noun(award, count)} · ${statusText(v, award)}` : statusText(v, award);
                const current = settings.overrides[award.id] ?? null;
                return (
                  <div className="form-row" key={award.id}>
                    <div>
                      <div>{award.emoji}&nbsp; {award.name}</div>
                      <div className={`caption ${v.kind === 'shown' ? '' : 'warn'}`}>{status}</div>
                    </div>
                    <div className="segmented small">
                      {([[null, 'Auto'], ['show', 'Show'], ['hide', 'Hide']] as [Override | null, string][]).map(([value, label]) => (
                        <button key={label} className={current === value ? 'on' : ''} onClick={() => setOverride(award.id, value)}>{label}</button>
                      ))}
                    </div>
                  </div>
                );
              })}
            </div>
          </section>
        );
      })}
    </div>
  );
}

// MARK: NSFW channels

export function NSFWPage({ snapshot, onChange }: { snapshot: ResultsSnapshot; onChange: (ids: string[] | null) => void }) {
  const selected = new Set(snapshot.nsfwChannelIDs);
  const channels = [...snapshot.channels].sort((a, b) => standardCompare(a.name, b.name));
  return (
    <div className="page form-page">
      <header className="page-header">
        <h1>NSFW channels</h1>
        <p className="secondary">
          Only messages in these channels count for the After Hours awards.{' '}
          {snapshot.nsfwOverride ? "You've picked these by hand." : "Ticked automatically from Discord's age-restricted setting."}
        </p>
        {snapshot.nsfwOverride && <button className="button" onClick={() => onChange(null)}>Use Discord's Age-Restricted Flags</button>}
      </header>
      <div className="card">
        {channels.map((c) => (
          <label className="form-row toggle-row" key={c.id}>
            <span>#{c.name} {c.isNSFW && <span className="badge">Age-restricted</span>}</span>
            <input type="checkbox" checked={selected.has(c.id)} onChange={(e) => {
              const next = new Set(selected);
              if (e.target.checked) next.add(c.id); else next.delete(c.id);
              onChange(Array.from(next));
            }} />
          </label>
        ))}
      </div>
    </div>
  );
}

// MARK: Likes

export function LikesPage({ snapshot, onChange }: { snapshot: ResultsSnapshot; onChange: (rule: LikeRule) => void }) {
  const rule = snapshot.likeRule;
  const explanation: Record<LikeMode, string> = {
    allReactions: 'Every reaction on a message, added up.',
    uniquePeople: snapshot.canCountPeople
      ? 'Different people who reacted at all, not counting the author or bots.'
      : 'Needs a scan with "Track who reacted" on. Until then this counts all reactions.',
    chosenEmoji: 'Only reactions with the emoji you pick below, added up.',
  };
  const chosen = new Set(rule.emoji.map((e) => e.replace(/️/g, '')));
  const toggleEmoji = (key: string) => {
    const norm = key.replace(/️/g, '');
    const emoji = chosen.has(norm) ? rule.emoji.filter((e) => e.replace(/️/g, '') !== norm) : [...rule.emoji, key];
    onChange({ ...rule, emoji });
  };
  return (
    <div className="page narrow">
      <header className="page-header">
        <h1>Likes</h1>
        <p className="secondary">What counts as a like for 🫶 Certified Banger. Switch and watch the top messages change below. Messages in NSFW channels are left out.</p>
      </header>
      <div className="segmented">
        {(Object.keys(LIKE_MODE_TITLES) as LikeMode[]).map((mode) => (
          <button key={mode} className={rule.mode === mode ? 'on' : ''} onClick={() => onChange({ ...rule, mode })}>{LIKE_MODE_TITLES[mode]}</button>
        ))}
      </div>
      <p className="secondary">{explanation[rule.mode]}</p>
      {rule.mode === 'chosenEmoji' && (
        <div className="list-section">
          <h3>Like emoji ({rule.emoji.length} picked)</h3>
          <div className="chips wrap">
            {snapshot.reactionOptions.map((o) => (
              <button key={o.key} className={`chip emoji-chip ${chosen.has(o.key.replace(/️/g, '')) || chosen.has(o.emoji.replace(/️/g, '')) ? 'tinted' : ''}`}
                onClick={() => toggleEmoji(o.key)}>
                <Emoji text={o.emoji} emojiKey={o.key} /> <span className="secondary">{o.count.toLocaleString('en-US')}</span>
              </button>
            ))}
          </div>
          <div className="row-inline">
            <button className="button" onClick={() => onChange({ mode: 'chosenEmoji', emoji: [...DEFAULT_LIKE_EMOJI] })}>Use the usual likes</button>
            <span className="secondary">{DEFAULT_LIKE_EMOJI.join(' ')}</span>
          </div>
        </div>
      )}
      <h3>Top messages right now</h3>
      {snapshot.likedPreview.length === 0 ? (
        <Empty icon="🫶" title="No likes yet" text={rule.mode === 'chosenEmoji' ? 'No message got any of the picked emoji.' : undefined} />
      ) : snapshot.likedPreview.map((m, i) => (
        <div className="liked-card" key={m.id}>
          <div className="liked-author">{i + 1}. {m.authorName}</div>
          {m.quote && <div className="quote">{m.quote}</div>}
          <div className="caption">{m.topReaction ? `${m.topReaction} · ` : ''}{countLabel(rule, m.likes)} · {formatDateTime(m.timestamp)}</div>
        </div>
      ))}
    </div>
  );
}

// MARK: Haikus

export function HaikuPage({ snapshot }: { snapshot: ResultsSnapshot }) {
  return (
    <div className="page narrow">
      <header className="page-header">
        <h1>🌸 Accidental Haikus</h1>
        <p className="secondary">Messages that happen to fall into 5-7-5 syllables. Syllables are counted by spelling, so a few may be off by one.</p>
      </header>
      {snapshot.haikus.length === 0 ? <Empty icon="🍃" title="No haikus yet" text="Nobody wrote one by accident. Yet." /> : (
        snapshot.haikus.map((h) => (
          <div className="haiku" key={h.messageID}>
            {h.lines.map((line, i) => <div className="haiku-line" key={i}>{line}</div>)}
            <div className="caption">— {h.author} · {h.channel} · {formatDateTime(h.date)}</div>
          </div>
        ))
      )}
    </div>
  );
}

// MARK: Setup guide

const STEPS: [string, string][] = [
  ['Create the bot', 'Go to discord.com/developers/applications → New Application. Name it anything (e.g. "Recap Bot").'],
  ['Turn on intents', 'Open the Bot tab. Under Privileged Gateway Intents, turn on Server Members Intent and Message Content Intent. Save.'],
  ['Copy the token', 'On the Bot tab, press Reset Token and copy it. Paste it into Bot token on the left. Treat it like a password.'],
  ['Invite it', 'OAuth2 → URL Generator: tick "bot", then the permissions View Channels and Read Message History. Open the generated URL and add the bot to your server.'],
  ['Scan', 'Press Connect, pick the server, then Scan Server. You can stop any time; progress is saved and resumes.'],
];

export function SetupGuide() {
  return (
    <div className="page narrow">
      <header className="page-header"><h1>Set up your recap bot</h1></header>
      {STEPS.map(([title, text], i) => (
        <div className="step" key={title}>
          <span className="step-number">{i + 1}</span>
          <div>
            <div className="strong">{title}</div>
            <div className="secondary selectable">{text}</div>
          </div>
        </div>
      ))}
      <p className="secondary">Private channels only get scanned if the bot's role can see them.</p>
      <div className="row-inline">
        <button className="button" onClick={() => api.openExternal('https://discord.com/developers/applications')}>Open Discord Developer Portal</button>
        <button className="button" onClick={() => api.openArchives()}>Open saved scans folder</button>
      </div>
    </div>
  );
}
