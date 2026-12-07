CREATE OR REPLACE FUNCTION public.bt_collect()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; v_n int := 0; v_satir int;
begin
  for r in
    select i.id, i.deneme, h.status_code, h.content, h.error_msg, h.timed_out
    from public.bilanco_takvim_istek i
    join net._http_response h on h.id = i.req and h.created >= i.at - interval '2 minutes'
    where i.durum = 'gonderildi'
  loop
    if r.status_code = 200 and jsonb_typeof(r.content::jsonb -> 'earnings') = 'array' then
      with x as (
        select e->>'code' kod, (e->>'date')::date donem, (e->>'report_date')::date rd, e->>'before_after_market' bam, e->>'currency' cur,
               (e->>'actual')::numeric act, (e->>'estimate')::numeric est, (e->>'difference')::numeric dif, (e->>'percent')::numeric pct
        from jsonb_array_elements(r.content::jsonb -> 'earnings') e
        where e->>'code' like '%.US' and e->>'date' is not null
      ), m as (
        select distinct on (x.kod, x.donem) x.*, k.permaticker
        from x join public.bt_kod() k on k.kod = x.kod and x.rd >= k.ilk and (k.son is null or x.rd <= k.son)
        order by x.kod, x.donem, x.rd desc
      ), up as (
        insert into public.bilanco_takvim as b (kod, donem, permaticker, report_date, before_after_market, currency, actual, estimate, difference, percent)
        select kod, donem, permaticker, rd, bam, cur, act, est, dif, pct from m
        on conflict (kod, donem) do update set permaticker = excluded.permaticker, report_date = excluded.report_date,
          before_after_market = excluded.before_after_market, currency = excluded.currency, actual = excluded.actual,
          estimate = excluded.estimate, difference = excluded.difference, percent = excluded.percent, guncellendi = now()
        where (b.permaticker, b.report_date, b.before_after_market, b.currency, b.actual, b.estimate, b.difference, b.percent)
          is distinct from (excluded.permaticker, excluded.report_date, excluded.before_after_market, excluded.currency, excluded.actual, excluded.estimate, excluded.difference, excluded.percent)
        returning 1
      )
      select count(*) into v_satir from up;
      update public.bilanco_takvim_istek set durum = 'tamam', satir = v_satir, hata = null where id = r.id;
    else
      update public.bilanco_takvim_istek
        set durum = case when r.deneme >= 4 then 'hata' else 'bekliyor' end,
            hata = coalesce(r.status_code::text, '') || ' ' || left(coalesce(r.error_msg, r.content, ''), 200)
      where id = r.id;
    end if;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;
