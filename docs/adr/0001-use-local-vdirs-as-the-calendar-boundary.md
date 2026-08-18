# Use local vdirs as the calendar boundary

Itsy Calendar reads and writes a local vdir Calendar Store while an external tool such as vdirsyncer owns remote accounts and synchronization. This preserves the local calendar integration expected from Itsycal without coupling the plugin to provider authentication, CalDAV conflict handling, or a heavyweight desktop PIM stack. Sync failures never hide valid local data; they appear as a compact actionable status with details and retry.
