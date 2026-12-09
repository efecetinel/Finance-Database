CREATE OR REPLACE FUNCTION public.ol_ozet(p_content text)
 RETURNS TABLE(durum text, opsiyon_var boolean, en_uzak_vade date, vade_sayisi integer, leaps_vade_sayisi integer, leaps_acik_pozisyon bigint, veri_tarihi date, mesaj text)
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
declare j jsonb; v_d date;
begin
  begin j := p_content::jsonb; exception when others then return query select 'hata', null::boolean, null::date, null::int, null::int, null::bigint, null::date, left(p_content,150); return; end;
  if j ? 'Information' or j ? 'Note' or j ? 'Error Message' then
    return query select 'tekrar', null::boolean, null::date, null::int, null::int, null::bigint, null::date, left(coalesce(j->>'Information', j->>'Note', j->>'Error Message'),150); return;
  end if;
  if jsonb_typeof(j->'data') = 'array' and jsonb_array_length(j->'data') > 0 then
    select max((e->>'date')::date) into v_d from jsonb_array_elements(j->'data') e;
    return query
    select 'tamam', true, max((e->>'expiration')::date), count(distinct e->>'expiration')::int,
           (count(distinct e->>'expiration') filter (where (e->>'expiration')::date > v_d + interval '12 months'))::int,
           coalesce(sum(nullif(e->>'open_interest','')::numeric) filter (where (e->>'expiration')::date > v_d + interval '12 months'),0)::bigint,
           v_d, left(j->>'message',150)
    from jsonb_array_elements(j->'data') e;
  elsif j ? 'message' then
    return query select 'tamam', false, null::date, 0, 0, 0::bigint, null::date, left(j->>'message',150);
  else
    return query select 'hata', null::boolean, null::date, null::int, null::int, null::bigint, null::date, left(p_content,150);
  end if;
end $function$;
