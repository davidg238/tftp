## 2.4.1 - 2026-05-24
Fix the transfer-ID race and contain a wedged-transmit hang (#5).

- `TFTPClient` now opens a fresh UDP socket (a new ephemeral local port) for
  each `read*`/`write*` transfer instead of reusing one socket for the life of
  the client. `open` keeps only the network and resolved server address. This
  stops a late datagram (a stray ACK or retransmit) aimed at a prior transfer's
  port from poisoning the next transfer as an "Unknown transfer ID" (RFC 1350
  §4). Public API and on-the-wire behavior are unchanged.
- Every engine send is now bounded by a deadline (`SEND-TIMEOUT-MS_`), so a
  stalled transmit path (e.g. a wedged WiFi TX) unwinds the transfer for the
  caller to retry instead of hanging forever; receives were already bounded.
- `TFTPClient` emits debug-level boundary logs around the unbounded
  network-setup steps (`net.open`, `dns-lookup`) and the per-transfer socket
  open (with its local port), to localize a hang on-device.

## 2.4.0 - 2026-05-23
Transport-neutral engine, request context, and transfer-complete event.

- New `channel` transport seam: `PacketChannel`/`Peer` interfaces plus
  `Datagram`, with `UdpChannel`/`UdpPeer` as the UDP implementation. The
  shared `Exchange` engine now drives any `PacketChannel`; its retry, TID
  enforcement, and option negotiation are unchanged.
- `Storage` gains an optional `Request` context (issuing `Peer` + the raw,
  un-stripped resource path) on `exists`/`size`/`reader-for`/`writer-for`,
  and a defaulted no-op `on-transfer-complete --op --resource --peer
  --bytes --ok` hook that fires exactly once per transfer (`ok=false` on
  reject, storage error, abort, or final-block commit failure).
- `ServerExchange` is fully transport-neutral: its source is a `Peer`, so a
  non-UDP transport can construct and drive it without modifying this
  package. UDP wrapping stays at the `TFTPServer` listener boundary.
- `TFTPClient` public API and on-the-wire behavior are unchanged; verified
  against a reference TFTP client and an ESP32 device over real UDP.
- Fix: a per-transfer task no longer throws during `TFTPServer.stop` when
  releasing its concurrency slot (captured semaphore, not the nulled field).

## 2.3.0 - 2026-05-09
Add TFTPServer.

- Server-side RRQ + WRQ with full RFC 2347/2348/2349 option
  negotiation (blksize, tsize, timeout).
- Pluggable Storage backend interface; FilesystemStorage bundled.
  `Storage.reader-for` returns `io.CloseableReader` so the
  per-transfer state machine can close the handle on every exit.
- Bounded concurrency via `--max-concurrent` (default 64); requests
  beyond the cap receive TFTP error 0 ("Server busy").
- Storage-error sentinels (`STORAGE-FILE-NOT-FOUND`,
  `STORAGE-ACCESS-DENIED`, `STORAGE-NO-SPACE`,
  `STORAGE-FILE-EXISTS`) map to TFTP error codes 1/2/3/6.
- Commit-before-final-ACK on WRQ: a backend `close` failure on the
  last block surfaces as a TFTP error rather than a silent partial
  write.
- Silent abort (no ERROR packet) on max-retry timeout, per RFC 1350
  convention; client still surfaces a descriptive throw.
- Refactor: extract abstract `Exchange` base from `ClientExchange`;
  client and server share retry, OACK validation, and TID
  enforcement.
- Reference-impl gates under `tests/`: `server_tftphpa_test.sh`
  (round-trip), `server_blksize_test.sh` (option negotiation),
  `server_burst_test.sh` (concurrency).

## 2.2.0 - 2024-03-06
Improve tests

## 2.1.1 - 2023-10-26
Read/write working

## 2.0.0 - 2023-10-16
Improve api.
Support for streaming writes.

## 1.0.0 - 2023-04-13
Initial public release