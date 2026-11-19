-- SNX-01 / SCH-10 / D-30: drop the unused `user_type` enum (the Phase 1
-- personas collector / curator / consigner). No column uses it.
drop type if exists public.user_type;
