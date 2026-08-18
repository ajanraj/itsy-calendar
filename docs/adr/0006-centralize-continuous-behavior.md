# Centralize continuous behavior

One resident Omarchy module owns calendar snapshots, polling, Calendar Alert delivery, hourly sound, and IPC while bar widgets remain presentation-only. Central ownership prevents duplicate Calendar Engine work and duplicate notifications when Omarchy renders the bar on multiple monitors.
