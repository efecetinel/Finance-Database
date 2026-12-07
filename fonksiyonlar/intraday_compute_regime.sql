CREATE OR REPLACE FUNCTION public.intraday_compute_regime(p_symbol text DEFAULT 'EURUSD'::text, p_confirm integer DEFAULT 5)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r record; v_dir text; v_heat text; v_cand text; v_run int := 0; v_n int := 0;
begin
  if p_symbol <> 'EURUSD' then return jsonb_build_object('status','unsupported_symbol'); end if;
  delete from intraday_regime_daily where symbol = p_symbol;
  insert into intraday_regime_daily(symbol, date, close, dist_ma50, atr14_pct, vol20, dir_pct, atr_pct_rank, vol_pct_rank, heat_pct, day_dir, day_heat, day_label)
  with d as (
    select (ts at time zone 'UTC')::date dt, max(high) h, min(low) l,
           (array_agg(close order by ts desc))[1] c, sum(volume) v
    from intraday_bars_4h group by 1
    having extract(isodow from (ts at time zone 'UTC')::date) < 6),
  d2 as (select *, lag(c) over (order by dt) pc from d),
  d3 as (select dt, c,
      (c - avg(c) over w50) / avg(c) over w50 dir,
      avg(greatest(h-l, abs(h-coalesce(pc,c)), abs(l-coalesce(pc,c))) / c) over w14 atr,
      avg(v) over w20 vol,
      row_number() over (order by dt) rn
    from d2 window w50 as (order by dt rows 49 preceding), w14 as (order by dt rows 13 preceding), w20 as (order by dt rows 19 preceding)),
  p as (select a.dt, a.c, a.dir, a.atr, a.vol,
      100.0 * count(*) filter (where b.dir < a.dir) / count(*) dp,
      100.0 * count(*) filter (where b.atr < a.atr) / count(*) ap,
      100.0 * count(*) filter (where b.vol < a.vol) / count(*) vp
    from d3 a join d3 b on b.rn between a.rn - 249 and a.rn
    where a.rn >= 300 group by a.dt, a.c, a.dir, a.atr, a.vol)
  select p_symbol, dt, c, dir, atr, vol, round(dp,2), round(ap,2), round(vp,2), round((ap+vp)/2,2),
    case when dp >= 66.67 then 'Boğa' when dp <= 33.33 then 'Ayı' else 'Yatay' end,
    case when (ap+vp)/2 >= 66.67 then 'hareketli' when (ap+vp)/2 <= 33.33 then 'durgun' else 'normal' end, null
  from p;
  update intraday_regime_daily set day_label = day_dir || ' ' || day_heat where symbol = p_symbol;
  for r in select date, day_dir, day_heat, day_label from intraday_regime_daily where symbol = p_symbol order by date loop
    v_n := v_n + 1;
    if v_dir is null then v_dir := r.day_dir; v_heat := r.day_heat; v_cand := null; v_run := 0;
    elsif r.day_label = v_dir || ' ' || v_heat then v_cand := null; v_run := 0;
    else
      if r.day_label = v_cand then v_run := v_run + 1; else v_cand := r.day_label; v_run := 1; end if;
      if v_run >= p_confirm then v_dir := r.day_dir; v_heat := r.day_heat; v_cand := null; v_run := 0; end if;
    end if;
    update intraday_regime_daily set regime_dir = v_dir, regime_heat = v_heat, regime = v_dir || ' ' || v_heat,
      pending_label = v_cand, pending_days = v_run, updated_at = now()
    where symbol = p_symbol and date = r.date;
  end loop;
  return jsonb_build_object('status','ok','days',v_n,'last',(select max(date) from intraday_regime_daily where symbol=p_symbol));
end $function$;
