-- PREPARED ONLY. Do not apply to production as part of the preview.
-- Review and wire the runtime checks before authorizing a rollout.
begin;
create table if not exists public.hub_td_suggestion_rollout (
  singleton boolean primary key default true check(singleton),
  enabled boolean not null default false
);
insert into public.hub_td_suggestion_rollout(singleton,enabled) values(true,false)
on conflict(singleton) do nothing;
create table if not exists public.hub_td_suggestion_agents (
  user_id uuid primary key references auth.users(id) on delete cascade,
  agent text not null unique check(agent in ('Eduarda','Brandy'))
);
alter table public.hub_td_suggestion_rollout enable row level security;
alter table public.hub_td_suggestion_agents enable row level security;
revoke all on public.hub_td_suggestion_rollout,public.hub_td_suggestion_agents from public,anon,authenticated;
grant select on public.hub_td_suggestion_rollout,public.hub_td_suggestion_agents to service_role;

create or replace function public.hub_td_suggestion_allowed(p_ticket_key text)
returns boolean language sql stable security definer set search_path = ''
as $$
 select coalesce((select enabled from public.hub_td_suggestion_rollout where singleton),false)
  and exists(select 1 from public.hub_td_suggestion_agents a where a.user_id=auth.uid())
  and exists(select 1 from public.tickets t where t.ticket_key=p_ticket_key
    and lower(t.source)='tutor doctor' and t.department='Marketing'
    and lower(trim(t.status)) in ('open','on hold','in progress')
    and not coalesce(t.is_deleted,false) and not coalesce(t.is_trashed,false))
$$;
revoke all on function public.hub_td_suggestion_allowed(text) from public,anon;
grant execute on function public.hub_td_suggestion_allowed(text) to authenticated;
commit;

-- Activation checklist, requiring separate authorization:
-- 1. Resolve the existing signed-in Auth user IDs for Eduarda and Brandy and
--    insert those two verified IDs only. This script leaves the allowlist empty.
-- 2. Wire this RPC into the client visibility check and server suggest_reply
--    branch with the caller JWT. Deny on missing data or error. On the server,
--    also verify ticket visibility under caller RLS before cache reads or model work.
--    Recheck for expected_version and retry. Never call this gate from normal
--    replies, existing manual drafts, forwarding, Plan with AI or quality checks.
-- 3. Separately test off, both named users, other agents, and other departments/brands.
-- 4. Confirm all normal send and reply paths remain independent of this feature.
--    Do not enable until explicit approval.
-- OFF SWITCH (operator only):
-- update public.hub_td_suggestion_rollout set enabled=false where singleton;
-- Disabling stops subsequent generation, cache reads and insert verification.
-- The UI should also close stale panels when the capability check turns false,
-- while leaving the ordinary editor and any text already inserted intact.
