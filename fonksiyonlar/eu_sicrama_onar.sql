CREATE OR REPLACE FUNCTION public.eu_sicrama_onar(p_sid bigint)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare d date[]; c float8[]; n int; i int := 2; j int; s int; r float8; ex text; k float8; adet int := 0; it int := 0;
begin
  select exchange into ex from public.symbols where id = p_sid;
  loop
    it := it + 1; exit when it > 60;
    select array_agg(date order by date), array_agg(close order by date) into d, c from public.daily_bars where symbol_id = p_sid and close > 0;
    n := coalesce(array_length(d,1),0);
    -- sıradaki ×100 sıçramayı bul
    s := 0;
    while i <= n loop
      r := ln(c[i]/c[i-1]);
      if abs(r - ln(100)) < 0.25 then s := 1; exit; elsif abs(r + ln(100)) < 0.25 then s := -1; exit; end if;
      i := i + 1;
    end loop;
    exit when s = 0;
    -- split ile açıklanıyor mu (±5 gün)
    if exists (select 1 from public.corp_splits x where x.symbol_id = p_sid and x.factor > 0 and abs(x.date - d[i]) <= 7
               and abs(ln(c[i]/c[i-1]) + ln(x.factor)) < 0.35) then
      i := i + 1; continue;
    end if;
    -- 15 bar içinde geri dönüş
    j := null;
    for m in i+1 .. least(n, i+15) loop
      if abs(ln(c[m]/c[m-1]) + s*ln(100)) < 0.25 then j := m; exit; end if;
    end loop;
    if j is not null then
      k := power(100, -s);
      update public.daily_bars set open=open*k, high=high*k, low=low*k, close=close*k, adj_close=adj_close*k
        where symbol_id = p_sid and date >= d[i] and date < d[j];
      insert into public.eu_onar_log(symbol_id, d1, d2, tur, carpan) values (p_sid, d[i], d[j-1], 'kisa_sicrama', k);
    elsif ex = 'LSE' then
      k := power(100, s);
      update public.daily_bars set open=open*k, high=high*k, low=low*k, close=close*k, adj_close=adj_close*k
        where symbol_id = p_sid and date < d[i];
      insert into public.eu_onar_log(symbol_id, d1, d2, tur, carpan) values (p_sid, d[1], d[i-1], 'birim_degisimi', k);
    else
      insert into public.corp_fix(symbol_id, date, factor, kaynak) values (p_sid, d[i], power(100, -s), 'tradelab#56 otomatik: ham fiyatta x100 sıçrama, EODHD split listesinde yok')
        on conflict do nothing;
      insert into public.eu_onar_log(symbol_id, d1, d2, tur, carpan) values (p_sid, d[i], d[i], 'eksik_split', power(100, -s));
      i := i + 1;
    end if;
    adet := adet + 1;
  end loop;
  return adet;
end $function$;
