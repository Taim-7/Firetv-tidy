# Protocol-aware discovery

The current test fixtures are App/Discovery.ps1 with tests/DiscoveryProtocol.Tests.ps1, tests/DiscoveryUI.Tests.ps1, Verification/discovery-protocol.py, and optional-cache.ps1. Legacy parallel-loopback / parallel-recheck and picker verification scripts from earlier releases exercised TCP-only fixtures and remain historical rollback evidence, rather than expected passes against the stricter protocol gate. The existing seven product suites also continue to run.

Protocol: https://android.googlesource.com/platform/packages/modules/adb/+/refs/heads/android14-release/protocol.txt
Fire TV debug approval: https://developer.amazon.com/docs/fire-tv/connecting-adb-to-device

A keyless ADB CNXN probe can identify an advertised AFT model, but AUTH is only proof of responding ADB and does not identify the manufacturer. The scanner does not send keys, connect/pair or invoke shell on a newly discovered device. Only already-authorized AFT ADB sessions from the current ADB device list have read-only model/manufacturer queried. No physical LAN/TV or Windows rendering was exercised in these fixtures.

Independent reviewer: six isolated loopback-only services, exact 1 confirmed AFT CNXN without trailing NUL and 1 separate AUTH-only in 894 ms; generic HTTP, Pixel ADB, bad magic and silent listener excluded. Each service received only the 31-byte CNXN handshake. No secrets/commands.
