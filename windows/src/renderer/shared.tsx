import type { RecapAPI } from '../main/preload';
import type { Entry } from '../core/types';
import type { UserInfo } from '../core/results';
import { formatValue } from '../core/text';

declare global {
  interface Window { recap: RecapAPI }
}
export const api = window.recap;

/** Error text without Electron's "Error invoking remote method" wrapper. */
export function errorText(error: unknown): string {
  const text = error instanceof Error ? error.message : String(error);
  return text.replace(/^Error invoking remote method '[^']+': (Error: )?/, '');
}

export type Page =
  | { kind: 'omitted' } | { kind: 'manageAwards' } | { kind: 'nsfwChannels' } | { kind: 'likes' } | { kind: 'haikus' }
  | { kind: 'awardShow' }
  | { kind: 'award'; id: string } | { kind: 'board'; id: string };

export interface Selection {
  guildID: string;
  page: Page;
}

export const samePage = (a: Page, b: Page) => a.kind === b.kind && ('id' in a ? a.id === (b as { id: string }).id : true);

const PALETTE = ['#5865f2', '#3ba55c', '#faa61a', '#ed4245', '#eb459e', '#9b59b6', '#1abc9c', '#e67e22', '#607d8b'];
function colorFor(id: string) {
  let h = 0;
  for (const c of id) h = (h * 31 + c.charCodeAt(0)) >>> 0;
  return PALETTE[h % PALETTE.length];
}

export function Avatar({ user, id, name, size }: { user?: UserInfo; id: string; name: string; size: number }) {
  const style = { width: size, height: size, fontSize: Math.round(size * 0.45), background: colorFor(id) };
  if (user?.avatarURL) {
    return <img className="avatar" style={style} src={user.avatarURL} alt="" loading="lazy" draggable={false}
      onError={(e) => { (e.target as HTMLImageElement).style.visibility = 'hidden'; }} />;
  }
  const initial = Array.from(name.trim())[0]?.toUpperCase() ?? '?';
  return <span className="avatar" style={style} aria-hidden>{initial}</span>;
}

/** One avatar, or two overlapping for a pair. */
export function PersonAvatar({ entry, users, size }: { entry: Entry; users: Map<string, UserInfo>; size: number }) {
  if (entry.people.length === 0) return null;
  if (entry.people.length === 1) {
    const id = entry.people[0];
    return <Avatar user={users.get(id)} id={id} name={entry.label} size={size} />;
  }
  return (
    <span className="avatar-pair" style={{ width: size * 1.6 }}>
      {entry.people.slice(0, 2).map((id) => {
        const u = users.get(id);
        return <Avatar key={id} user={u} id={id} name={u?.name ?? '?'} size={size} />;
      })}
    </span>
  );
}

export const format = formatValue;

export function Empty({ icon, title, text }: { icon: string; title: string; text?: string }) {
  return (
    <div className="empty">
      <div className="empty-icon">{icon}</div>
      <h2>{title}</h2>
      {text && <p className="secondary">{text}</p>}
    </div>
  );
}

/** A reaction emoji: Unicode as text, a custom server emoji ("pog:123") as its picture from Discord. */
export function Emoji({ text, emojiKey }: { text: string; emojiKey?: string }) {
  const custom = emojiKey && /^(\w+):(\d+)$/.exec(emojiKey);
  if (!custom) return <>{text}</>;
  return <img className="custom-emoji" src={`https://cdn.discordapp.com/emojis/${custom[2]}.png?size=48`} alt={text} title={text}
    onError={(e) => { const img = e.target as HTMLImageElement; img.replaceWith(document.createTextNode(text)); }} />;
}
