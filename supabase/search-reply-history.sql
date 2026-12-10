-- Additive: uses the existing suggestion gate and the caller's ticket/thread RLS.
begin;
create or replace function public.hub_search_reply_history(p_ticket_key text, p_terms text default '', p_before timestamptz default null)
returns table(number text, subject text, url text, excerpt text, request_text text, answer_text text)
language plpgsql stable security invoker set search_path = '' as $$
declare q text; cutoff timestamptz;
begin
  if auth.uid() is null or not coalesce(public.hub_td_suggestion_allowed(p_ticket_key),false) then
    raise exception 'Suggestion access unavailable' using errcode='42501';
  end if;
  select case when trim(coalesce(p_terms,'')) <> '' then left(p_terms,300)
    else left(concat_ws(' ',t.subject,i.body),450) end, coalesce(i.stamp,t.created_at_zoho)
    into q,cutoff from public.tickets t left join lateral (
      select left(coalesce(nullif(x.content_text,''),nullif(x.summary,''),regexp_replace(left(x.content_html,2500),'<[^>]+>',' ','g')),700) body,x.created_at_zoho stamp
      from public.ticket_threads x where x.ticket_key=t.ticket_key and x.direction='in'
      order by x.created_at_zoho desc nulls last,x.id desc limit 1
    ) i on true where t.ticket_key=p_ticket_key and t.source='Tutor Doctor' and t.department='Marketing'
      and not coalesce(t.is_deleted,false) and not coalesce(t.is_trashed,false);
  if cutoff is null then raise exception 'Current ticket history unavailable'; end if;
  cutoff:=least(cutoff,coalesce(p_before,cutoff));
  return query
  with terms as materialized (
    select array(select w from unnest(tsvector_to_array(to_tsvector('pg_catalog.english',q))) w
     where length(w)>2 and w not in ('ticket','thank','hello','pleas','help','tutor','doctor','market','email','regard','team','sent','need','would','could')) words
  ), scope as materialized (
    select t.ticket_key,t.ticket_number::text n,t.subject s,t.ticket_url u
    from public.tickets t where t.ticket_key<>p_ticket_key and lower(t.source)='tutor doctor'
      and t.department='Marketing' and not coalesce(t.is_deleted,false) and not coalesce(t.is_trashed,false)
  ), messages as materialized (
    select x.ticket_key,x.direction,x.created_at_zoho stamp,
      left(split_part(left(coalesce(nullif(x.content_text,''),x.summary,''),3000),'-----Original Message-----',1),2800) body
    from public.ticket_threads x join scope s on s.ticket_key=x.ticket_key
    where x.created_at_zoho<cutoff and x.direction in ('in','out') and not coalesce(x.is_forward,false)
  ), requests as (
    select distinct on (m.ticket_key) m.ticket_key,m.body from messages m
      where m.direction='in' and trim(m.body)<>'' order by m.ticket_key,m.stamp
  ), replies as (
    select distinct on (m.ticket_key) m.ticket_key,m.body,m.stamp from messages m
      where m.direction='out' and trim(m.body)<>'' order by m.ticket_key,m.stamp desc
  ), ranked as (
    select s.n,s.s,s.u,i.body request_body,a.body reply_body,a.stamp,
      cardinality(array(select unnest(k.words) intersect
        select unnest(tsvector_to_array(to_tsvector('pg_catalog.english',
          concat_ws(' ',s.s,left(i.body,650),left(a.body,850))))))) score,
      cardinality(k.words) term_count
    from scope s join requests i using(ticket_key) join replies a using(ticket_key) cross join terms k
  )
  select r.n,r.s,r.u,left(r.reply_body,260),left(r.request_body,2200),r.reply_body
  from ranked r where r.term_count>0 and r.score>=least(2,r.term_count)
  order by r.score desc,r.stamp desc,r.n limit 6;
end $$;
revoke all on function public.hub_search_reply_history(text,text,timestamptz) from public,anon;
grant execute on function public.hub_search_reply_history(text,text,timestamptz) to authenticated;
-- Same interface as the existing assistant lookup; suggestions and manual searches
-- use the same corpus. Existing cached drafts are not rewritten.
create or replace function public.hub_td_marketing_precedents(p_ticket_key text,p_topic text,p_before timestamptz)
returns table(ticket_number text,ticket_url text,subject text,request text,sent_reply text)
language sql stable security invoker set search_path='' as $
  select h.number,h.url,h.subject,h.request_text,h.answer_text
  from public.hub_search_reply_history(p_ticket_key,p_topic,p_before) h
$;
revoke all on function public.hub_td_marketing_precedents(text,text,timestamptz) from public,anon;
grant execute on function public.hub_td_marketing_precedents(text,text,timestamptz) to authenticated;
commit;
