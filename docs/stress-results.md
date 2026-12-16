# Gotify stress test · 15 December 2026

Apple M4, 32 GiB, macOS 27.0.1. Apple silicon release build with an isolated test identity and a compiled-in workload driver. Gotify 2.9.0 ran in Docker on loopback. The driver bypassed Keychain setup, paused notifications and suppressed permission prompts. Four Applications generated synthetic Markdown text without external images or website previews. The app loaded 2,000 Messages and received three bursts of 200. Each round checked the final live ID and cache count, requested five Quick View and main window cycles, and forced five reconnects. The driver did not verify every rendered frame or individual stream ID.

| Elapsed | Checkpoint | Physical footprint (MB) | Mean CPU | Peak sampled CPU |
| --- | --- | ---: | ---: | ---: |
| 6 s | Connected, windows hidden | 75.0 | 16.4% | 95.3% |
| 37 s | Round 1 | 108.0 | 81.9% | 107.3% |
| 65 s | Round 2 | 116.3 | 85.4% | 106.9% |
| 99 s | Round 3 | 116.2 | 88.8% | 106.3% |
| 135 s | After 35 seconds idle | 115.8 | 0.0% | 0.6% |

vmmap reported a 119.0 MB peak physical footprint. ps sampled CPU and RSS about once per second. CPU is per core and averages cover each interval. Peak sampled RSS was 218,144 KiB. No direct child processes were observed at those intervals. Short-lived helpers could be missed. Docker and the workload generator are excluded. The first checkpoint includes initial window creation. The isolated identity had cached test data from an earlier interrupted run. The script now creates a fresh identity per run.

The first leaks scan flagged 295 allocations totaling 14,864 bytes. The final scan flagged 296 totaling 14,912 bytes, all under the same three NSXPCConnection roots for LNDaemonApplicationInterface. A minimal SwiftUI window on this machine showed the same three root types with 291 allocations totaling 14,608 bytes. This is consistent with shared framework behavior. The signed processes restricted inspection, and leaks cannot rule out reachable abandoned objects. No additional Gotify-specific root was identified. This short run cannot rule out slow growth or establish a reduction over the previous app.

The main remaining performance concern is burst CPU and throughput. Every live arrival still publishes and persists a bounded snapshot. A longer run with pictures, link previews and notification delivery would cover additional allocations.

Run the commands in the README to repeat the workload.

## Follow-up after batching and hidden-window changes

Same Mac and workload as above, with a fresh test identity. The driver verified the complete set of 2,000 expected IDs at each burst before cycling the windows. The first run's idle phase and some build and test activity overlapped this run. These are process measurements from individual runs, not controlled averages across trials.

| Elapsed | Checkpoint | Physical footprint (MB) | Mean CPU | Peak sampled CPU |
| --- | --- | ---: | ---: | ---: |
| 6 s | Connected | 71.6 | 9.1% | 53.3% |
| 14 s | Round 1 | 79.3 | 28.5% | 55.6% |
| 24 s | Round 2 | 80.1 | 29.9% | 85.3% |
| 33 s | Round 3 | 80.7 | 44.7% | 79.2% |
| 68 s | After 35 seconds idle | 80.0 | 0.0% | 0.0% |

Peak footprint was 115.1 MB. No child processes were sampled. The active interval fell from 93 to 27 seconds. The final restricted leaks scan reported 415 allocations totaling 19,888 bytes under three LNDaemonApplicationInterface XPC roots. That is more than the original control, with the same root types. No Gotify-specific root was identified. This cannot rule out longer-term retention.

Live arrivals share a snapshot for up to 80 ms or 128 new IDs before a flush is requested. Normal quit and successful deletion flush pending data. An abrupt termination can lose pending local updates until the next server refresh.
