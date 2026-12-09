-- Dead Reckoning Web: Canonical Supabase schema and per-table RLS policies.
-- Tables: public.profiles, public.leaderboard_runs.
-- Partitioning: (level_id, mode) where mode in ('manual', 'autopilot').

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- 1. Profiles
-- ---------------------------------------------------------------------------
create table if not exists public.profiles (
    id uuid primary key references auth.users (id) on delete cascade,
    handle text not null unique
        check (
            char_length(trim(handle)) between 2 and 24
            and handle ~ '^[A-Za-z0-9_-]+$'
        ),
    created_at timestamptz not null default now()
);

alter table public.profiles enable row level security;

drop policy if exists profiles_select_public on public.profiles;
create policy profiles_select_public
    on public.profiles
    for select
    to anon, authenticated
    using (true);

drop policy if exists profiles_insert_own on public.profiles;
create policy profiles_insert_own
    on public.profiles
    for insert
    to authenticated
    with check (auth.uid() = id);

drop policy if exists profiles_update_own on public.profiles;
create policy profiles_update_own
    on public.profiles
    for update
    to authenticated
    using (auth.uid() = id)
    with check (auth.uid() = id);

-- ---------------------------------------------------------------------------
-- 2. Leaderboard Runs
-- ---------------------------------------------------------------------------
create table if not exists public.leaderboard_runs (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references public.profiles (id) on delete cascade,
    handle text not null
        check (char_length(trim(handle)) between 2 and 24),
    level_id text not null
        check (char_length(trim(level_id)) between 1 and 32),
    mode text not null
        check (mode in ('manual', 'autopilot')),
    seed bigint not null
        check (seed >= 0),
    capability_mask bigint not null default 1
        check (capability_mask >= 1),
    script_source text,
    manual_inputs jsonb,
    run_hash text not null
        check (char_length(trim(run_hash)) = 64),
    score integer not null
        check (score >= 0 and score <= 1000),
    fuel_used real not null
        check (fuel_used >= 0),
    avg_gas_per_tick real not null default 0
        check (avg_gas_per_tick >= 0),
    script_length integer not null default 0
        check (script_length >= 0),
    ticks_elapsed integer not null
        check (ticks_elapsed >= 0),
    verified boolean not null default false,
    verification_status text not null default 'pending'
        check (verification_status in ('pending', 'verified', 'rejected')),
    verification_notes text,
    created_at timestamptz not null default now(),
    constraint leaderboard_runs_mode_payload_check check (
        (
            mode = 'autopilot'
            and script_source is not null
            and char_length(trim(script_source)) > 0
        )
        or (
            mode = 'manual'
            and manual_inputs is not null
            and jsonb_typeof(manual_inputs) = 'array'
        )
    )
);

-- Indexes for fast verified leaderboard queries across all 4 ranked metrics
-- and fast pending-queue polling by the authoritative headless verifier.
create index if not exists idx_leaderboard_runs_verified_score
    on public.leaderboard_runs (level_id, mode, score desc, ticks_elapsed asc)
    where verified = true and verification_status = 'verified';

create index if not exists idx_leaderboard_runs_verified_fuel_used
    on public.leaderboard_runs (level_id, mode, fuel_used asc, score desc)
    where verified = true and verification_status = 'verified';

create index if not exists idx_leaderboard_runs_verified_avg_gas
    on public.leaderboard_runs (level_id, mode, avg_gas_per_tick asc, score desc)
    where verified = true and verification_status = 'verified';

create index if not exists idx_leaderboard_runs_verified_script_length
    on public.leaderboard_runs (level_id, mode, script_length asc, score desc)
    where verified = true and verification_status = 'verified';

create index if not exists idx_leaderboard_runs_pending_queue
    on public.leaderboard_runs (created_at asc)
    where verification_status = 'pending';

-- Server-side trigger preventing non-service-role clients from self-certifying runs.
create or replace function public.enforce_pending_leaderboard_run()
returns trigger
language plpgsql
security definer
as $$
begin
    if coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role' then
        new.verified := false;
        new.verification_status := 'pending';
        new.verification_notes := null;
    end if;
    return new;
end;
$$;

drop trigger if exists trg_enforce_pending_leaderboard_run on public.leaderboard_runs;
create trigger trg_enforce_pending_leaderboard_run
    before insert on public.leaderboard_runs
    for each row
    execute function public.enforce_pending_leaderboard_run();

alter table public.leaderboard_runs enable row level security;

drop policy if exists leaderboard_runs_select_verified on public.leaderboard_runs;
create policy leaderboard_runs_select_verified
    on public.leaderboard_runs
    for select
    to anon, authenticated
    using (verified = true and verification_status = 'verified');

drop policy if exists leaderboard_runs_select_own on public.leaderboard_runs;
create policy leaderboard_runs_select_own
    on public.leaderboard_runs
    for select
    to authenticated
    using (auth.uid() = user_id);

drop policy if exists leaderboard_runs_insert_own_pending on public.leaderboard_runs;
create policy leaderboard_runs_insert_own_pending
    on public.leaderboard_runs
    for insert
    to authenticated
    with check (
        auth.uid() = user_id
        and verified = false
        and verification_status = 'pending'
    );
