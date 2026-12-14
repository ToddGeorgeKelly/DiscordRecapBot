// Number rounds: chat guesses the main (big-spot) winner's number instead of who wins. Ported from NumberRound.swift.
//
// The rules:
// - The number is the big spot's: the count winner's count, or the per-message winner's rate when that side has the
//   big spot (a rate-only award, or the spotlight). A percent rate is guessed as a percent (53, not 0.53).
// - A guess is the first number in the message: "1500", "1,500", "1.5k", "~2k msgs", "42%". Mentions and custom
//   emoji don't count as numbers. No number, no guess. The newest guess per person counts.
// - Scoring is dense 3/2/1 by distance: the closest distance gets 3, the next distinct distance 2, the next 1.
//   Tied distances share the place, and the next distance takes the very next place.
import { type Tile, isMosts, rateLeads } from './showTile';
import { valueText } from './rateBoard';
import { formatValue } from './text';

/** The number a number round guesses, as shown on stage, and the question that asks for it. */
export interface NumberAnswer {
  /** In the units people guess: a count, a percent (53 for 53%), or a per-message rate. */
  value: number;
  /** "1,234", "53%", or "1.4". */
  text: string;
  /** "How many messages did the winner send?" */
  question: string;
}

/** The first number in a chat message, read loosely. Null when there's none. */
export function numberGuess(text: string): number | null {
  // Mentions, channels, and custom emoji carry IDs that aren't guesses.
  const cleaned = text.replace(/<[^>]*>/g, ' ');
  for (const match of cleaned.matchAll(/(\d{1,3}(?:,\d{3})+|\d+)?(?:\.(\d+))?([kKmM](?![a-zA-Z]))?/g)) {
    const whole = match[1]?.replace(/,/g, '');
    const fraction = match[2];
    if (whole === undefined && fraction === undefined) continue;
    let value = Number(`${whole ?? '0'}.${fraction ?? '0'}`);
    if (!Number.isFinite(value)) continue;
    switch (match[3]?.toLowerCase()) {
      case 'k': value *= 1_000; break;
      case 'm': value *= 1_000_000; break;
    }
    return value;
  }
  return null;
}

/** Dense 3/2/1 points for the closest guesses to `target`, by voter. Voters further off than third place are missing. */
export function numberPoints(guesses: Map<string, number>, target: number): Map<string, number> {
  const distances = new Map([...guesses].map(([voter, guess]) => [voter, Math.abs(guess - target)]));
  const places = [...new Set(distances.values())].sort((a, b) => a - b).slice(0, 3);
  const points = new Map<string, number>();
  for (const [voter, distance] of distances) {
    const place = places.indexOf(distance);
    if (place >= 0) points.set(voter, 3 - place);
  }
  return points;
}

/** The question for a count board, by board ID. Boards missing here get a generic one with the award's line. */
export const NUMBER_QUESTIONS: Record<string, string> = {
  messages: 'How many messages did the winner send?',
  messagesTenPlus: 'How many messages did the winner send?',
  nightOwl: 'How many messages did the winner send between midnight and 5 AM?',
  earlyBird: 'How many messages did the winner send between 5 and 8 AM?',
  workHours: 'How many messages did the winner send Monday to Friday, 9 to 5?',
  weekend: 'How many messages did the winner send on Saturdays and Sundays?',
  bestDay: 'How many messages did the winner send on their biggest day?',
  averageLength: "How many characters long is the winner's average message?",
  reactionsReceived: 'How many reactions did the winner get?',
  images: 'How many images did the winner post?',
  gifs: 'How many GIFs did the winner post?',
  links: 'How many links did the winner share?',
  allCaps: 'How many all-caps messages did the winner send?',
  questions: 'How many messages with a question mark did the winner send?',
  laughs: 'How many laughing messages did the winner send?',
  emojis: 'How many emoji did the winner type?',
  editRate: "What percent of the winner's messages got edited?",
  pins: "How many of the winner's messages got pinned?",
  mentionsGiven: 'How many @mentions did the winner make?',
  mentionsReceived: 'How many times was the winner @mentioned?',
  repliesReceived: 'How many replies did the winner get?',
  monologues: 'How many runs of 5+ messages in a row did the winner have?',
  chatKills: 'How many chats went quiet for 4+ hours right after the winner?',
  chatRevivals: 'How many dead chats did the winner revive?',
  streak: "How many days long was the winner's posting streak?",
  channelsPosted: 'How many channels did the winner post in?',
  haikus: 'How many accidental haikus did the winner write?',
  pangrams: 'How many messages using every letter did the winner send?',
  palindromes: 'How many palindromes did the winner send?',
  keyboardSmashes: 'How many keyboard smashes did the winner send?',
  nice: 'How many messages with a 69 or 420 did the winner send?',
  wishes: 'How many messages did the winner send at exactly 11:11?',
  selfReplies: 'How many times did the winner reply to themselves?',
  nsfwMessages: 'How many NSFW messages did the winner send?',
};

/** The number a number round on this tile guesses: the big spot's. Undefined on a Server Mosts tile or with no winner. */
export function numberAnswer(tile: Tile): NumberAnswer | undefined {
  if (isMosts(tile)) return undefined;
  const row = tile.rateWinners[0];
  if (rateLeads(tile) && row) {
    return row.display === 'percentOfMessages'
      ? { value: row.rate * 100, text: valueText(row), question: `What percent of the winner's messages? ${tile.award.goesTo}` }
      : { value: row.rate, text: valueText(row), question: `How many ${row.unit.many} per message did the winner get?` };
  }
  const entry = tile.winners[0];
  if (!entry) return undefined;
  const question = tile.award.isCustom ? undefined : NUMBER_QUESTIONS[tile.award.boardID];
  return { value: entry.value, text: formatValue(entry.value), question: question ?? `What's the winner's number? ${tile.award.goesTo}` };
}
