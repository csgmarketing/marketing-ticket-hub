create or replace function public.hub_td_marketing_precedents(
  p_ticket_key text, p_topic text, p_before timestamptz
)
returns table(ticket_number text, ticket_url text, subject text, request text, sent_reply text)
language sql stable security invoker set search_path = ''
as $$
  with intent as (
    select case
      when p_topic ~* '\mreviews?\M' and p_topic ~* '(google|rallio|business profile)' then 'review'
      when p_topic ~* '(brochure|tri.fold|flyer|canva|poster|marketing materials)' then 'creative'
      when p_topic ~* '(web.?form|website|postal code|post.?code)' and p_topic ~* '(redirect|rout|new .*lead|form entries)' then 'lead'
      else null end as area
  ), search as (
    select area, case area
      when 'review' then to_tsquery('english','review & (google | rallio | listing | profile)')
      when 'creative' then to_tsquery('english','brochure | flyer | poster | canva | (marketing & material)')
      when 'lead' then to_tsquery('english','lead & (form | route | website | recipient | postcode | postal | territory | redirect)')
      else null end as query from intent
  )
  select t.ticket_number::text, t.ticket_url, t.subject,
    left(inbound.body, 2200), left(outbound.body, 2800)
  from public.tickets t
  cross join search
  join lateral (
    select coalesce(nullif(x.content_text, ''), x.summary) body
    from public.ticket_threads x
    where x.ticket_key=t.ticket_key and x.direction='in' and x.created_at_zoho < p_before
    order by x.created_at_zoho, x.id limit 1
  ) inbound on inbound.body is not null
  join lateral (
    select coalesce(nullif(x.content_text, ''), x.summary) body
    from public.ticket_threads x
    where x.ticket_key=t.ticket_key and x.direction='out' and not coalesce(x.is_forward,false)
      and x.created_at_zoho < p_before
    order by x.created_at_zoho desc, x.id desc limit 1
  ) outbound on outbound.body is not null
  where t.ticket_key <> p_ticket_key and lower(t.source)='tutor doctor'
    and t.department='Marketing' and not coalesce(t.is_deleted,false) and not coalesce(t.is_trashed,false)
    and to_tsvector('english', coalesce(t.subject,'') || ' ' || left(inbound.body,650) || ' ' || left(outbound.body,850)) @@ search.query
    and case search.area
      when 'review' then t.subject ~* '\mreviews?\M'
      when 'creative' then t.subject ~* '(brochure|flyer|poster|canva|marketing materials)'
      when 'lead' then t.subject ~* '\mleads?\M' and t.subject ~* '(redirect|rout|postal|territor|recipient)'
      else false end
  order by ts_rank(to_tsvector('english',coalesce(t.subject,'') || ' ' || left(inbound.body,650) || ' ' || left(outbound.body,850)), search.query) desc,
    ts_rank(to_tsvector('english',left(inbound.body,650)), search.query) desc,
    t.created_at_zoho desc
  limit 5
$$;
revoke all on function public.hub_td_marketing_precedents(text,text,timestamptz) from public, anon;
grant execute on function public.hub_td_marketing_precedents(text,text,timestamptz) to authenticated, service_role;
