# Use a Rust calendar engine

Calendar Store queries and mutations run in a short-lived Rust executable behind a versioned JSON protocol. Rust adds multi-architecture release artifacts, but provides a typesafe, memory-efficient, dependency-free runtime without vendored Python packages; the chosen calendar library must first pass fixtures covering recurrence, detached overrides, custom timezones, DST, and lossless mutation.
