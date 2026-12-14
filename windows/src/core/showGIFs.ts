// The GIFs the two GIF slides play. Ported from the types in ShowGIFs.swift. The Windows port doesn't collect them
// yet (they come from Server Mosts), so a show made here has none and those slides show their rows without a GIF.

/** A message that posted a GIF. The archive keeps no playable media (Discord's file links expire, and a Tenor link
 *  is a web page), so at show time the message is fetched again for fresh links. */
export interface GIFSource {
  channelID: string;
  messageID: string;
}

/** One GIF the show can play, as counted by Server Mosts. */
export interface GIFRef {
  /** The Server Mosts key, like `tenor:12345` or `file:party.gif`; `upload:<messageID>` for an unnamed upload. */
  key: string;
  label: string;
  /** A lasting public link to post in chat so Discord plays it there (Tenor, Giphy, or a web .gif). Undefined for uploads. */
  link?: string;
  /** The first few messages that posted it, tried in order. */
  sources: GIFSource[];
}

/** Most-posted GIF's rows by Server Mosts key, and each person's go-to GIF for Reaction GIF Dispenser by user ID. */
export interface ShowGIFs {
  byKey: Map<string, GIFRef>;
  byPerson: Map<string, GIFRef>;
}

export const emptyShowGIFs = (): ShowGIFs => ({ byKey: new Map(), byPerson: new Map() });
