# Calls media isolation

Remote call media is decoded outside the Telegram process. The app embeds `CallsMediaHelper.xpc` (`org.telegram.calls.RemoteVideo`). It links the same WebRTC, libvpx, dav1d and Opus libraries as the app, and its only entitlement is the app sandbox. The app-side client (`packages/CallsMediaIsolation`, product `CallsRemoteVideoClient`) has no software video decoder and no Opus parser. The state machines are in [STATE_MACHINES.md](../STATE_MACHINES.md#sandboxed-call-media-callsmediahelper).

## What runs where

| Media | Where it is decoded |
|---|---|
| Remote Opus audio (1:1 and group calls) | `CallsMediaHelper`, through a shared PCM mapping per decoder |
| Remote VP8 and VP9 video | `CallsMediaHelper`; each frame is published as an IOSurface the renderer leases. The proxy also handles AV1, but the decoder factory doesn't advertise AV1 today. |
| Remote H.264 and H.265 video | VideoToolbox, which decodes in Apple's `VTDecoderXPCService` |
| Our own camera, screen and microphone | In the app (encoding, not untrusted input) |
| RTP/RTCP packets after SRTP decryption | In the app: `RtpTransport::DemuxPacket` in `submodules/tg_owt` |

## Bootstrap drop

The App Sandbox still lets the helper look up pasteboard, LaunchServices (`lsopen`), WindowServer, Dock, tccd, CARenderServer and other mach services. A nested `sandbox_init` returns EPERM inside App Sandbox, so the helper removes its bootstrap port instead. The code is in `service/CallsBootstrapDrop.hpp`. The drop runs once in `accept()`, before the first peer connection is resumed:

- clear `TASK_BOOTSTRAP_PORT`;
- set `bootstrap_port` to null;
- release every user reference to the old name, including libxpc's (it held 5);
- clear the registered ports if one still names it;
- confirm through `mach_port_space_info` that no name in the task still refers to that port.

The drop happens after launchd check-in. New connections from the app arrive on the listener's receive right, so reconnects need no lookup. Everything the helper does afterwards works without the bootstrap port: IOSurfaces (IOKit main port), shared mappings, semaphores, the realtime worker, `audio_hold`, the watchdog and `task_info`. Logging also keeps working, because the info-level line logged before `xpc_main` sets up os_log.

After the drop, `bootstrap_look_up` and `xpc_connection_create_mach_service` fail with EPIPE (32). libxpc logs a non-fatal "failed to do a bootstrap look-up" line for each attempt.

To confirm the drop:
- the helper logs `CallsMediaHelper: bootstrap dropped=1 released=N remaining=0`;
- every reply carries `bootstrap_dropped`;
- Debug app builds log `CallsMediaHelper: helper <pid> bootstrap dropped 1` with `RTC_LOG` once per audio handshake and once per video transport.

Debug helpers also answer a `bootstrap_report` op with lookups before and after the drop. The Xcode target defines no `DEBUG`, so the op is never compiled into the shipped helper.

## Switches

`CallsRemoteSoftwareVideo` and `CallsRemoteOpusAudio` live in the standard user defaults. Both read true when unset. Debug builds show them under Developer Settings → Debugging as "Sandbox Call Video (next call)" and "Sandbox Call Audio (next call)". Each factory reads its switch when a call starts.

## Failure behavior

- **Video:** a helper crash, an invalid reply or the decode deadline returns `WEBRTC_VIDEO_CODEC_ERROR` and requests a keyframe. The deadline is 40 ms up to 1280×720 and grows with the pixel count of the last keyframe, up to 160 ms. Retries back off 250/500/1,000 ms and reset after 30 decoded frames. There is no in-app fallback decoder.
- **Audio:** while the helper starts or reconnects, NetEq holds packets (up to 200 packets or 1 MiB) and plays muted frames or concealment. A slow helper is not a failure. A late request stays outstanding, NetEq conceals the ticks it misses, and the result is discarded when it arrives. The decoder keeps its state, so the next packet decodes exactly as in an uninterrupted stream. The connection is replaced only after an XPC connection error or interruption, a helper exit, an invalid reply, an attributed fault, or a handshake or request with no answer for 2 s. A payload whose native fault crashes the helper is quarantined for the rest of the process.
- **Audio reconnects:** all decoders in the process share one backoff. It starts at 50 ms and doubles up to 400 ms. After a failure only one decoder probes the helper, and the others connect once its handshake succeeds. A connection counts as stable after 1 s, and a stable connection clears the backoff. The breaker counts only helper failures (connection errors, exits, invalid replies); a 2 s stall backs off but is not counted. After 8 helper failures in a row without a stable connection, the breaker opens: no more launches, and remote Opus audio stays silent until the last decoder is destroyed at the end of the call. Each failure and the breaker are logged with `RTC_LOG`. With a helper that dies on connect, an 11-source group call launches it 18 times in total and opens the breaker after about 2 s.
- **Helper priority:** an app's XPC service is throttled (task priority 4, realtime threads demoted to priority-4 timeshare) unless it is handling or holding a message from the app. `ProcessType` in the `XPCService` dictionary does not change this. The audio path uses shared memory and semaphores, not messages, so between handshakes the worker was not realtime. Under load it went unscheduled for hundreds of milliseconds. Each audio connection now sends an `audio_hold` request after its handshake. The helper keeps that reply until the session ends, which keeps the boost: task priority 31 and a realtime worker at priority 97, checked in a probe service. The worker reports its effective scheduling mode in the shared mapping, and the client logs once per connection if it is not realtime.
- **Hung video decode:** a native decoder can't be cancelled mid-call. After 200 ms the helper marks the payload faulted, so the client quarantines it; the client has already given up and reconnects with a new session. Audio and other video sessions keep running. The helper exits only if the decode is still running after 2 s.
- **Limits:** the helper exits on an audio operation stuck for 200 ms, a video decode stuck for 2 s, or a footprint above 512 MiB. One 20 ms watchdog timer checks every session and samples the footprint every 250 ms; it is suspended while the helper has no sessions.

## Measurements

- **Lab, video:** the in-process and helper decoders were compared in the same run. For 720p/1080p VP8, VP9 and AV1, added p95 latency was 0.09–0.79 ms.
- **Lab, many streams and recovery:** twelve simultaneous 320×180 streams kept frame integrity and surface reuse. Recovery was checked with eight crashes and eight watchdog timeouts next to a healthy stream.
- **Lab, audio:** under 1 ms added p95 per decode.
- **Live calls, 2026-11-17:** in a group call and a 1:1 call, Opus decoding ran only in the helper, at about 0.3% CPU. Video from the iOS peers arrived as H.264/H.265.
- **Live group call under load, 2026-11-17 (load average ~87):** the client treated replies later than 200 ms as broken connections. That caused 72 reconnects with backoffs up to 3.2 s, and the breaker opened, silencing remote audio for the rest of the call. The cause was the throttled helper, see Helper priority.
- **Lab, stalls and load (in-process helper, `tests/run.sh`, `CALLS_AUDIO_HOG=36`):**

  | Case | Before | After |
  |---|---|---|
  | 300 and 600 ms stalls | 3 transports, 2 gate failures, 50 decodes not bit-exact | 1 transport, no gate failure, bit-exact, decoding resumes 0.2 ms after the helper answers |
  | Ten 250 ms stalls in 3.4 s | 5 transports, 4 gate failures | 1 transport, no gate failure |
  | Connection invalidated | Audio back after 110 ms | Audio back after 60 ms |
  | 36 busy threads, background-QoS worker | 6 transports, 5 gate failures, 292 of 300 ticks concealed | 1 transport, 264 ticks concealed |
  | 36 busy threads, realtime worker | — | 1 tick of 300 concealed |

## Open work

- RTP/RTCP parsing is still in the app. Moving it means moving the whole receive pipeline after SRTP decryption into the helper.
- The VP8/VP9 path has been exercised in the lab but not yet in a live call.

## Tests

`packages/CallsMediaIsolation/tests/bootstrap/run.sh <scratch>` builds the real helper sources into a sandboxed XPC service, signed ad hoc by default; `BOOTSTRAP_LAB_SIGN_IDENTITY` overrides the signer. The service gets a new test-only bundle identifier on every run. A host app talks to it through the real audio and video client transports, which are repointed at that identifier. The harness checks that:
- lookups succeed before the drop and fail after it;
- the special port and the global are null and no name refers to the old port;
- 75 Opus packets decode bit-exact under `audio_hold` without a "not realtime" warning;
- 12 VP8 frames decode into IOSurfaces;
- a second connection is accepted by the same helper process after the first closed.

`packages/CallsMediaIsolation/tests/run.sh` builds and runs three suites:
- **Transport:** shared memory, deadlines and crash attribution.
- **Reconnect gate:** the backoff, the single probe, the breaker and the launch count for a dead helper, on a simulated clock.
- **Audio:** the real transport, proxy and mixer against an in-process helper session. It covers:
  - a late decode keeping stream order (bit-exact with an uninterrupted decode);
  - 300 and 600 ms helper stalls and ten 250 ms stalls, which keep one connection, record no gate failure and stay bit-exact;
  - an invalidated connection recovering after the 50 ms backoff;
  - a dead helper backing off while NetEq holds packets, until the breaker opens after 18 launches;
  - NetEq not resetting the decoder after a missed decode;
  - the mixer under add/remove churn, and the video deadline.

  With `CALLS_AUDIO_HOG=<threads>`, the suite instead runs 6 s of decoding under that many busy threads, with a realtime and with a background-QoS helper worker. It compiles `neteq_impl.cc` from `submodules/tg_owt` so it tests the submodule source, and links the WebRTC and libopus builds from `core-xprojects`; without them the suite is skipped.
