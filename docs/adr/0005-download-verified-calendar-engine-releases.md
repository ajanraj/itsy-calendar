# Download verified Calendar Engine releases

Explicit setup downloads the architecture-specific Calendar Engine pinned by the plugin version, verifies its SHA-256 digest, and stores it under the user's XDG data directory. This keeps binaries and historical binary blobs out of the plugin repository while requiring neither Cargo nor a Python runtime. Non-mutating update checks run every four days and on demand; installation uses Omarchy's reviewed plugin-update flow, and a protocol mismatch asks before downloading the matching engine rather than executing an unattended update.
