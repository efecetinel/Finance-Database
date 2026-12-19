CREATE OR REPLACE FUNCTION public.ds_takvim_collect()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
-- son başarılı EODHD takvim yanıtı: bugünden sonraki eodhd satırları yenilenir
declare q record; n int := 0;
begin
  select i.id, h.status_code, h.content, h.error_msg into q from ds_istek i join net._http_response h on h.id=i.req and h.created >= i.at - interval '2 minutes'
   where i.tur='eodhd_takvim' and i.durum='gonderildi' order by i.id desc limit 1;
  if q.id is null then return -1; end if;
  if q.status_code = 200 and q.content ~ '^\s*\{' then
    perform public.yonetim_sil('ds_bilanco', $$kaynak='eodhd' and e >= current_date$$);
    insert into ds_bilanco (permaticker, e, kaynak)
    with x as (select split_part(j->>'code','.',1) kod, (j->>'report_date')::date rd, j->>'before_after_market' z
               from jsonb_array_elements((q.content::jsonb)->'earnings') j where j->>'code' like '%.US' and j->>'report_date' is not null),
    p as (select distinct on (x.kod, x.rd) t.permaticker,
            case when x.z ilike 'after%' then (case extract(isodow from x.rd) when 5 then x.rd+3 when 6 then x.rd+2 else x.rd+1 end)
                 else (case extract(isodow from x.rd) when 6 then x.rd+2 when 7 then x.rd+1 else x.rd end) end e
          from x join sh_tickers2 t on t.ticker = x.kod and not t.isdelisted)
    select permaticker, e, 'eodhd' from p where e >= current_date on conflict do nothing;
    get diagnostics n = row_count;
    update ds_istek set durum='bitti', satir=n where id=q.id;
  else
    update ds_istek set durum='hata', hata=coalesce(q.status_code::text,'')||' '||left(coalesce(q.error_msg,q.content,''),150) where id=q.id;
  end if;
  return n;
end $function$;
