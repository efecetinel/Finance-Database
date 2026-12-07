CREATE OR REPLACE FUNCTION public.swing_build_ath(p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
 SET statement_timeout TO '1800s'
AS $function$
-- ATHunter build_ath_events mantığı. Farklar: geçmiş 2010'dan başlar (2010 öncesi tepe görülmez; pre2016_high yok),
-- likidite sıralaması borsadan çıkanlar dahil, rs_score ve haber kaynağı (gap_reasons) yok → katalizör yalnız 'bilanco' / 'bilinmiyor'.
declare P jsonb; v_rv text; v_elim numeric := 0.25; v_ins integer; v_hist integer; v_post integer;
  p_min_months numeric; p_split_days int; p_min_history int; p_min_post_range numeric; p_ma_jump numeric;
  v_start date := make_date(p_year,1,1); v_end date := make_date(p_year,12,31);
begin
  select version, params into v_rv, P from swing_rule_sets where setup = 'ATH' and is_active;
  p_min_months := coalesce((P->>'min_months')::numeric, 6); p_split_days := coalesce((P->>'split_days')::int, 3);
  p_min_history := coalesce((P->>'min_history')::int, 250); p_min_post_range := coalesce((P->>'min_post_range')::numeric, 0.01);
  p_ma_jump := coalesce((P->>'ma_jump')::numeric, 0.10);
  delete from swing_ath_raw where rule_version = v_rv and event_date between v_start and v_end;

  create temp table _ath_b on commit drop as
  with uni as (
    select s.id, s.code, s.exchange as ex
    from symbols s join swing_liq liq on liq.symbol_id = s.id and liq.year = p_year
    where s.exchange in ('US','IS') and s.type = 'hisse'
      and liq.median_turnover is not null and liq.turnover_rank >= v_elim
      and swing_list_eligible(s.code, s.name, s.exchange, s.extra->>'venue')
  ),
  r as (
    select u.id, u.code, u.ex, p.date, p.adj_close::float8 as c,
           max(p.adj_close::float8) over (partition by u.id order by p.date rows between unbounded preceding and 1 preceding) as rm,
           row_number() over (partition by u.id order by p.date) - 1 as hist
    from uni u join daily_bars p on p.symbol_id = u.id
    where p.adj_close is not null and p.date <= v_end
  ),
  rec as (select r.* from r where r.c > coalesce(r.rm, -1e30)),
  chain as (
    select rec.*, lag(c) over w as prev_close, lag(date) over w as prev_date
    from rec window w as (partition by id order by date)
  )
  select * from chain
  where date between v_start and v_end
    and prev_close is not null and prev_date is not null
    and (date - prev_date) / 30.44 >= p_min_months
    and round((date - prev_date) / 30.44, 1) >= p_min_months
    and not exists (select 1 from swing_splits sp where sp.symbol_id = chain.id
                    and sp.split_date between chain.date - p_split_days and chain.date + p_split_days);

  create temp table _ath_c on commit drop as
  select b.*, pr.post_rng, pr.post_n, st.volume, st.high, st.low, st.rc, st.av50, st.sma50, st.n50, st.d5, st.pc1, st.d1
  from _ath_b b
  left join lateral (select avg((p.high - p.low) / nullif(p.close,0)) post_rng, count(*) post_n
     from (select p.high, p.low, p.close from daily_bars p where p.symbol_id = b.id and p.date > b.date order by p.date limit 10) p) pr on true
  left join lateral (select
      max(x.volume) filter (where x.rn = 1) as volume, max(x.high::float8) filter (where x.rn = 1) as high,
      max(x.low::float8) filter (where x.rn = 1) as low, max(x.close::float8) filter (where x.rn = 1) as rc,
      avg(x.volume) filter (where x.rn between 2 and 51) as av50, avg(x.adj_close::float8) filter (where x.rn <= 50) as sma50,
      count(*) filter (where x.rn <= 50) as n50, max(x.date) filter (where x.rn = 6) as d5,
      max(x.adj_close::float8) filter (where x.rn = 2) as pc1, max(x.date) filter (where x.rn = 2) as d1
    from (select p.date, p.volume, p.high, p.low, p.close, p.adj_close, row_number() over (order by p.date desc) rn
          from daily_bars p where p.symbol_id = b.id and p.date <= b.date and p.adj_close is not null
          order by p.date desc limit 51) x) st on true;

  select count(*) into v_hist from _ath_c where hist < p_min_history;
  select count(*) into v_post from _ath_c where not (hist < p_min_history) and post_n >= 10 and post_rng < p_min_post_range and c / nullif(pc1,0) - 1 >= p_ma_jump;

  insert into swing_ath_raw (symbol_id, exchange, code, event_date, prev_peak_close, prev_peak_date, months_since,
    rule_version, base_depth_pct, break_margin_pct, rvol, close_pos, sma50_dist_pct, earnings_near, catalyst)
  select c.id, c.ex, c.code, c.date, c.prev_close, c.prev_date, round((c.date - c.prev_date) / 30.44, 1), v_rv,
    round(((bm.mn / c.prev_close - 1) * 100)::numeric, 2),
    round(((c.c / c.prev_close - 1) * 100)::numeric, 2),
    round((c.volume / nullif(c.av50, 0))::numeric, 2),
    round(((c.rc - c.low) / nullif(c.high - c.low, 0))::numeric, 2),
    case when c.n50 >= 50 then round(((c.c / c.sma50 - 1) * 100)::numeric, 2) end,
    exists (select 1 from events ec where ec.symbol_id = c.id and ec.event_type = 'bilanço' and ec.event_date between coalesce(c.d5, c.date - 7) and c.date),
    case when exists (select 1 from events ec where ec.symbol_id = c.id and ec.event_type = 'bilanço' and ec.event_date between coalesce(c.d5, c.date - 7) and c.date) then 'bilanco' else 'bilinmiyor' end
  from _ath_c c
  left join lateral (select min(p.adj_close::float8) mn from daily_bars p where p.symbol_id = c.id and p.date >= c.prev_date and p.date <= c.date) bm on true
  where not (c.hist < p_min_history)
    and not (c.post_n >= 10 and c.post_rng < p_min_post_range and coalesce(c.c / nullif(c.pc1,0) - 1 >= p_ma_jump, false))
  on conflict (symbol_id, event_date, rule_version) do nothing;
  get diagnostics v_ins = row_count;
  drop table _ath_c; drop table _ath_b;
  return jsonb_build_object('year', p_year, 'inserted', v_ins, 'elim_history', v_hist, 'elim_post_range', v_post);
end $function$;
