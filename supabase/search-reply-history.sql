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
    else concat_ws(' ',t.subject,t.subject,i.body) end, coalesce(i.stamp,t.created_at_zoho)
    into q,cutoff from public.tickets t left join lateral (
      select left(coalesce(nullif(x.content_text,''),nullif(x.summary,''),regexp_replace(x.content_html,'<[^>]+>',' ','g')),700) body,x.created_at_zoho stamp
      from public.ticket_threads x where x.ticket_key=t.ticket_key and x.direction='in'
      order by x.created_at_zoho desc nulls last,x.id desc limit 1
    ) i on true where t.ticket_key=p_ticket_key and t.source='Tutor Doctor' and t.department='Marketing'
      and not coalesce(t.is_deleted,false) and not coalesce(t.is_trashed,false);
  if cutoff is null then raise exception 'Current ticket history unavailable'; end if;
  cutoff:=least(cutoff,coalesce(p_before,cutoff));
  return query
  with words as (
    select w from unnest(tsvector_to_array(to_tsvector('pg_catalog.english',q))) w
    where length(w)>2 and w not in ('ticket','thank','hello','pleas','help','tutor','doctor','market','email','regard','team','sent','need','would','could')
  ), material as (
    select t.ticket_key,t.ticket_number::text n,t.subject s,t.ticket_url u,x.direction,x.created_at_zoho stamp,
      left(regexp_replace(coalesce(nullif(x.content_text,''),nullif(regexp_replace(x.content_html,'<[^>]+>',' ','g'),''),x.summary,''),E'(?in)^([>]|On .+ wrote:|From: |-----Original Message-----).*$(.|\n)*','',''),5000) body
    from public.tickets t join public.ticket_threads x using(ticket_key)
    where t.ticket_key<>p_ticket_key and t.source='Tutor Doctor' and t.department='Marketing'
      and not coalesce(t.is_deleted,false) and not coalesce(t.is_trashed,false)
      and x.created_at_zoho<cutoff and x.direction in ('in','out') and not coalesce(x.is_forward,false)
  ), docs as (
    select m.*,to_tsvector('pg_catalog.english',body) vec from material m where trim(body)<>''
  ), hits as (
    select d.*,array(select w from words where d.vec @@ plainto_tsquery('pg_catalog.simple',w)) matched
    from docs d
  ), answers as (
    select distinct on(ticket_key) * from hits where direction='out'
    order by ticket_key,cardinality(matched) desc,stamp desc
  ), ranked as (
    select a.*, (
      select count(*) from words where w=any(a.matched)
        or to_tsvector('pg_catalog.english',coalesce(a.s,'')) @@ plainto_tsquery('pg_catalog.simple',w)
        or exists(select 1 from hits h where h.ticket_key=a.ticket_key and h.direction='in' and w=any(h.matched))
    ) overlap from answers a
  )
  select n,s,u,left(body,260),
    (select left(h.body,2200) from hits h where h.ticket_key=ranked.ticket_key and h.direction='in'
     order by cardinality(h.matched) desc,h.stamp limit 1),left(body,2800) from ranked
    where overlap>=greatest(1,least(2,(select count(*) from words)))
    order by overlap desc,cardinality(matched) desc,stamp desc,n limit 6;
end $$;
revoke all on function public.hub_search_reply_history(text,text,timestamptz) from public,anon;
grant execute on function public.hub_search_reply_history(text,text,timestamptz) to authenticated;
-- Same interface as the existing assistant lookup; suggestions and manual searches
-- use the same corpus. Existing cached drafts are not rewritten.
create or replace function public.hub_td_marketing_precedents(p_ticket_key text,p_topic text,p_before timestamptz)
returns table(ticket_number text,ticket_url text,subject text,request text,sent_reply text)
language sql stable security invoker set search_path='' as $$
  select h.number,h.url,h.subject,h.request_text,h.answer_text
  from public.hub_search_reply_history(p_ticket_key,p_topic,p_before) h
$$;
revoke all on function public.hub_td_marketing_precedents(text,text,timestamptz) from public,anon;
grant execute on function public.hub_td_marketing_precedents(text,text,timestamptz) to authenticated;
commit;
