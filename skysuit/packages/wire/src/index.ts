export { WireClient, wireSocketPath } from "./client.js";
export type { WireClientOptions } from "./client.js";
export {
  DEFAULT_LINK_PORT,
  LINK_TOKEN_FILENAME,
  linkCandidates,
  linkTokenPath,
  postLinkReply,
  readLinkToken,
  resolveLinkBase,
  tailnetIPv4,
} from "./link-door.js";
export type { LinkCandidateOptions, LinkReplyInput, ResolveLinkOptions } from "./link-door.js";
export type {
  WireDrawInput,
  WireDrawResult,
  WireEvent,
  WireLedger,
  WireMarkInput,
  WireMarkResult,
  WireMethod,
  WireObserveInput,
  WireRequest,
  WireResponse,
  WireSayResult,
  WireState,
} from "./protocol.js";
