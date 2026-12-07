CREATE OR REPLACE FUNCTION public.unit_fix(p_symbol bigint, p_av text)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare j record; n int := 0; ml date; mr date; our_l float8; our_r float8; av_l float8; av_r float8; k float8; dfrom date; dto date;
begin
  -- 2026-11-12: EODHD birim hatası (sent/dolar, ~100x/1000x). Split'le açıklanamayan >20x günlük sıçramada hangi tarafın yanlış olduğunu
  -- Alpha Vantage ay sonu ham kapanışıyla (av_m.cl) belirler, yanlış dönemi AV'ye ölçekler. Kayıt: unit_fix_log.
  for j in select date, close, pc, prev_d from (select date, close, lag(close) over (order by date) pc, lag(date) over (order by date) prev_d from daily_bars where symbol_id=p_symbol and close>0) x
           where pc>0 and (close/pc > 20 or close/pc < 0.05)
             and not exists (select 1 from corp_splits s where s.symbol_id=p_symbol and s.kind='split' and s.in_price and abs(s.date - x.date) <= 5) order by date loop
    ml := (date_trunc('month', j.prev_d) - interval '1 day')::date;  -- sıçramadan önceki ay sonu
    mr := (date_trunc('month', j.date) + interval '1 month' - interval '1 day')::date; -- sıçrama ayının sonu
    select close into our_l from daily_bars where symbol_id=p_symbol and date<=ml order by date desc limit 1;
    select close into our_r from daily_bars where symbol_id=p_symbol and date<=mr order by date desc limit 1;
    select cl into av_l from av_m where av_code=p_av and m=date_trunc('month',ml)::date;
    select cl into av_r from av_m where av_code=p_av and m=date_trunc('month',mr)::date;
    if av_l is null or av_r is null or our_l is null or our_r is null then continue; end if;
    if abs(ln(our_l/av_l)) > ln(5) and abs(ln(our_r/av_r)) < ln(2) then
      k := av_l/our_l; select coalesce(max(date)+0, '1900-01-01') into dfrom from (select date from daily_bars where 1=0) z; dfrom := '1900-01-01'; dto := j.prev_d;
      insert into unit_fix_log values (p_symbol, j.date, 'önce', k, dfrom, dto);
    elsif abs(ln(our_r/av_r)) > ln(5) and abs(ln(our_l/av_l)) < ln(2) then
      k := av_r/our_r; dfrom := j.date; dto := '2999-12-31';
      insert into unit_fix_log values (p_symbol, j.date, 'sonra', k, dfrom, dto);
    else continue; end if;
    update daily_bars set open=open*k, high=high*k, low=low*k, close=close*k, volume=round(volume/k)
      where symbol_id=p_symbol and date between dfrom and dto;
    n := n+1;
    exit; -- bir seferde tek düzeltme; tekrar çağrılır
  end loop;
  return n;
end $function$;
