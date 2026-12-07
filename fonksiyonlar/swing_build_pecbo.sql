CREATE OR REPLACE FUNCTION public.swing_build_pecbo(p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
 SET statement_timeout TO '1800s'
AS $function$
-- ATHunter build_pecbo_events_v6 birebir mantık; kaynak tablolar TradeLab (daily_bars, symbols, events, swing_splits). Parametreler aktif PECBO kural setinden.
declare P jsonb; v_rv text; v_start date; v_end date; v_ins integer; v_b double precision; v_nb int;
  p_min_gap numeric; p_max_wait int; p_short_max int; p_ema_tol numeric; p_min_rvol numeric; p_atr_mult numeric; p_atr_len int; p_min_price numeric;
  p_min_vol_mult numeric; p_min_dollar_vol numeric; p_ema_len int; p_ema_warmup int; p_min_gap_close numeric; p_close_pos numeric; p_req_ph boolean;
  p_base_min_bars int; p_base_max_range_atr numeric; p_base_tol numeric; p_min_body numeric; p_kol2_break text; p_gap_fill_tol numeric; p_kol2_require_base boolean;
begin
  select version, params into v_rv, P from swing_rule_sets where setup = 'PECBO' and is_active;
  p_min_gap := coalesce((P->>'min_gap')::numeric, 0.03); p_max_wait := coalesce((P->>'max_wait')::int, 30); p_short_max := coalesce((P->>'short_max')::int, 5);
  p_ema_tol := coalesce((P->>'ema_tol')::numeric, 0.08); p_min_rvol := coalesce((P->>'min_rvol')::numeric, 0.75); p_atr_mult := coalesce((P->>'atr_mult')::numeric, 1.5);
  p_atr_len := coalesce((P->>'atr_len')::int, 14); p_min_price := coalesce((P->>'min_price')::numeric, 2); p_min_vol_mult := coalesce((P->>'min_vol_mult')::numeric, 2);
  p_min_dollar_vol := coalesce((P->>'min_dollar_vol')::numeric, 5000000); p_ema_len := coalesce((P->>'ema_len')::int, 20); p_ema_warmup := coalesce((P->>'ema_warmup')::int, 60);
  p_min_gap_close := coalesce((P->>'min_gap_close')::numeric, 0.02); p_close_pos := coalesce((P->>'close_pos')::numeric, 0.65);
  p_req_ph := coalesce((P->>'require_gap_above_prev_high')::boolean, true); p_base_min_bars := coalesce((P->>'base_min_bars')::int, 2);
  p_base_max_range_atr := coalesce((P->>'base_max_range_atr')::numeric, 1.5); p_base_tol := coalesce((P->>'base_tol')::numeric, 0.5);
  p_min_body := coalesce((P->>'min_body')::numeric, 0.35); p_kol2_break := coalesce(P->>'kol2_break', 'prev_high'); p_gap_fill_tol := coalesce((P->>'gap_fill_tol')::numeric, 0.01);
  p_kol2_require_base := coalesce((P->>'kol2_require_base')::boolean, false);

  v_start := greatest(make_date(p_year,1,1), date '2010-07-01');
  v_end   := make_date(p_year,12,31);
  v_b := 1 - 2.0 / (p_ema_len + 1);
  v_nb := greatest(p_base_min_bars, 1);
  if v_start > v_end then return jsonb_build_object('year', p_year, 'skipped', true); end if;
  delete from swing_pecbo_raw where gap_year = p_year and rule_version = v_rv;

  with px as (
    select p.symbol_id, s.code, p.date, p.close::float8 as raw_close, p.volume,
           p.open::float8 * coalesce(p.adj_close, p.close)::float8 / p.close::float8 as o,
           coalesce(p.high, p.close)::float8 * coalesce(p.adj_close, p.close)::float8 / p.close::float8 as h,
           coalesce(p.low, p.close)::float8 * coalesce(p.adj_close, p.close)::float8 / p.close::float8 as l,
           coalesce(p.adj_close, p.close)::float8 as c,
           row_number() over (partition by p.symbol_id order by p.date) as rn
    from daily_bars p join symbols s on s.id = p.symbol_id
    where s.exchange = 'US' and s.type = 'hisse'
      and p.date between v_start - 200 and v_end + 60
      and p.close > 0 and p.open is not null
  ),
  feat0 as (
    select px.*,
      lag(c) over w as prev_c, lag(h) over w as prev_hh, lag(raw_close) over w as prev_raw, lag(date) over w as prev_date,
      avg(volume) over w50 as avg_vol50, avg(raw_close * volume) over w50 as avg_dv50, count(*) over w50 as n50
    from px
    window w as (partition by symbol_id order by date),
           w50 as (partition by symbol_id order by date rows between 50 preceding and 1 preceding)
  ),
  feat1 as (
    select f.*, avg(greatest(h - l, abs(h - prev_c), abs(l - prev_c))) over wa as atr, count(prev_c) over wa as atr_n
    from feat0 f window wa as (partition by symbol_id order by rn rows between p_atr_len - 1 preceding and current row)
  ),
  feat as (
    select f.*,
      max(h - l) over wb as b_maxr, min(h - l) over wb as b_minr, max(h) over wb as b_top,
      lag(atr) over (partition by symbol_id order by rn) as b_atr,
      lag(atr_n) over (partition by symbol_id order by rn) as b_atr_n,
      lag(date, v_nb) over (partition by symbol_id order by rn) as b_start,
      max(h - l) over we as e_maxr, min(h - l) over we as e_minr, max(h) over we as e_top,
      lag(date, v_nb - 1) over (partition by symbol_id order by rn) as e_start
    from feat1 f
    window wb as (partition by symbol_id order by rn rows between v_nb preceding and 1 preceding),
           we as (partition by symbol_id order by rn rows between v_nb - 1 preceding and current row)
  ),
  gaps as (
    select f.symbol_id, f.code, f.date as gap_date, f.rn, f.prev_c as prev_close,
           f.o / f.prev_c - 1 as gap_pct, f.volume::numeric / nullif(f.avg_vol50, 0) as vol_mult
    from feat f
    where f.date between v_start and v_end
      and f.n50 = 50 and f.rn > p_ema_warmup and f.volume > 0 and f.prev_raw >= p_min_price
      and f.o >= f.prev_c * (1 + p_min_gap)
      and f.c >= f.prev_c * (1 + p_min_gap_close)
      and (not p_req_ph or (f.o > f.prev_hh and f.c > f.prev_hh))
      and f.volume >= p_min_vol_mult * f.avg_vol50
      and f.avg_dv50 >= p_min_dollar_vol
      and not exists (select 1 from swing_splits sp where sp.symbol_id = f.symbol_id and sp.split_date between f.date - 3 and f.date + 3)
      and exists (select 1 from events ec where ec.symbol_id = f.symbol_id and ec.event_type = 'bilanço'
        and ((ec.event_time = 'seans öncesi' and ec.event_date = f.date)
          or (ec.event_time = 'kapanış sonrası' and ec.event_date = f.prev_date)
          or (ec.event_time = 'bilinmiyor' and ec.event_date in (f.date, f.prev_date))))
  ),
  win as (
    select g.symbol_id, g.code, g.gap_date, g.prev_close, g.gap_pct, g.vol_mult,
           x.rn, x.rn - g.rn as k, x.rn - (g.rn - p_ema_warmup) as j,
           x.date, x.o, x.h, x.l, x.c, x.volume, x.avg_vol50, x.prev_hh, x.atr, x.atr_n,
           x.b_maxr, x.b_minr, x.b_top, x.b_atr, x.b_atr_n, x.b_start,
           x.e_maxr, x.e_minr, x.e_top, x.e_start,
           (x.rn - g.rn - v_nb + 1 >= 1 and x.atr_n = p_atr_len and x.e_maxr > 0
             and x.e_maxr <= p_base_max_range_atr * x.atr
             and (x.e_maxr - x.e_minr) / x.e_maxr <= p_base_tol) as e_valid
    from gaps g join feat x on x.symbol_id = g.symbol_id and x.rn between g.rn - p_ema_warmup and g.rn + p_max_wait
  ),
  ema as (
    select w.*,
      (power(v_b, j) * (first_value(c::double precision) over wg
        + (1 - v_b) * sum(case when j >= 1 then c::double precision * power(v_b, -j) else 0 end) over wg))::numeric as ema20,
      max(case when e_valid then k end) over (partition by symbol_id, gap_date order by j rows between unbounded preceding and 1 preceding) as lastb_k
    from win w
    window wg as (partition by symbol_id, gap_date order by j rows between unbounded preceding and current row)
  ),
  s1 as (
    select e.*,
      (e.k - v_nb >= 1 and e.b_atr_n = p_atr_len and e.b_maxr > 0
        and e.b_maxr <= p_base_max_range_atr * e.b_atr
        and (e.b_maxr - e.b_minr) / e.b_maxr <= p_base_tol
        and e.c > e.b_top) as base_ok
    from ema e
    where e.k >= 1 and e.k <= p_max_wait
      and e.c > e.o and e.h > e.l
      and (e.c - e.l) >= p_close_pos * (e.h - e.l)
      and abs(e.c - e.o) / (e.h - e.l) >= p_min_body
  ),
  cand as (
    select s1.*, 'kisa_kons'::text as branch, 1 as pri from s1 where base_ok and k - v_nb <= p_short_max
    union all
    select s1.*, 'ema20', 2 from s1
    where l <= ema20 * (1 + p_ema_tol) and volume >= p_min_rvol * avg_vol50
      and case when p_kol2_break = 'base_top' then base_ok else c > prev_hh end
      and (not p_kol2_require_base or lastb_k is not null)
  ),
  firstbreak as (
    select symbol_id, gap_date, min(k) as bk from win where k >= 0 and l < prev_close * (1 - p_gap_fill_tol) group by 1, 2
  ),
  trig as (
    select distinct on (c.symbol_id, c.gap_date) c.* from cand c
    left join firstbreak fb on fb.symbol_id = c.symbol_id and fb.gap_date = c.gap_date
    where fb.bk is null or fb.bk >= c.k
    order by c.symbol_id, c.gap_date, c.k, c.pri
  )
  insert into swing_pecbo_raw (symbol_id, code, gap_date, gap_year, prev_close, gap_pct, volume_mult,
    cons_start_date, trigger_date, entry_close, stop_price, stop_pct, atr14, avwap_at_trigger, cons_high, cons_days,
    rule_version, trigger_branch, ema20_at_trigger)
  select t.symbol_id, t.code, t.gap_date, p_year, t.prev_close, t.gap_pct, t.vol_mult,
    case when p_kol2_require_base and t.branch = 'ema20' then lb.e_start when t.base_ok then t.b_start end,
    t.date, t.c,
    t.c - p_atr_mult * t.atr, (t.c - p_atr_mult * t.atr) / t.c - 1, case when t.atr_n = p_atr_len then t.atr end,
    av.avwap,
    case when p_kol2_require_base and t.branch = 'ema20' then lb.e_top when t.base_ok then t.b_top end,
    case when p_kol2_require_base and t.branch = 'ema20' then v_nb when t.base_ok then v_nb end,
    v_rv, t.branch, t.ema20
  from trig t
  left join win lb on p_kol2_require_base and t.branch = 'ema20'
    and lb.symbol_id = t.symbol_id and lb.gap_date = t.gap_date and lb.k = t.lastb_k
  left join lateral (
    select sum((x.h + x.l + x.c) / 3 * x.volume) / nullif(sum(x.volume), 0) as avwap
    from win x where x.symbol_id = t.symbol_id and x.gap_date = t.gap_date and x.k between 0 and t.k
  ) av on true
  on conflict (symbol_id, gap_date, rule_version) do nothing;
  get diagnostics v_ins = row_count;
  return jsonb_build_object('year', p_year, 'rule_version', v_rv, 'inserted', v_ins);
end $function$;
