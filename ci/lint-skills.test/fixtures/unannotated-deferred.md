---
name: unannotated-deferred
description: Use when scheduling something on a recurring basis.
---

# Unannotated Deferred Tool

This skill calls `CronCreate` directly without ever mentioning that the tool
is deferred and must be loaded first. A reader will hit InputValidationError.
