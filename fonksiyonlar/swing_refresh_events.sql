CREATE OR REPLACE FUNCTION public.swing_refresh_events()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
 SET statement_timeout TO '1800s'
AS $function$
declare v_ath_ver text; v_pe_ver text; v_moved int := 0; v_del int := 0; v_ath int; v_pe int;
begin
  select version into v_ath_ver from swing_rule_sets where setup = 'ATH' and is_active;
  select version into v_pe_ver from swing_rule_sets where setup = 'PECBO' and is_active;

  insert into swing_events (setup, exchange, symbol_id, code, event_date, trigger_date, params)
  select 'ATH', a.exchange, a.symbol_id, a.code, a.event_date, null,
         jsonb_build_object('year', extract(year from a.event_date)::int, 'industry', coalesce(f.gic_industry, f.industry, s.industry),
           'prev_peak_close', a.prev_peak_close, 'prev_peak_date', a.prev_peak_date, 'months_since', a.months_since,
           'since_class', case when a.months_since < 12 then '6to12' when a.months_since < 24 then '12to24' else 'gt24' end,
           'rule_version', a.rule_version, 'base_depth_pct', a.base_depth_pct, 'break_margin_pct', a.break_margin_pct, 'rvol', a.rvol,
           'close_pos', a.close_pos, 'sma50_dist_pct', a.sma50_dist_pct, 'earnings_near', a.earnings_near, 'catalyst', a.catalyst)
  from swing_ath_raw a join symbols s on s.id = a.symbol_id left join fund_snapshot f on f.symbol_id = a.symbol_id
  where a.rule_version = v_ath_ver
  on conflict (setup, exchange, code, event_date) do update set symbol_id = excluded.symbol_id, params = excluded.params;

  insert into swing_events as ce (setup, exchange, symbol_id, code, event_date, trigger_date, params)
  select 'PECBO', s.exchange, b.symbol_id, b.code, b.gap_date, b.trigger_date,
         jsonb_build_object('gap_pct', b.gap_pct, 'volume_mult', b.volume_mult, 'prev_close', b.prev_close,
           'cons_start_date', b.cons_start_date, 'entry_close', b.entry_close, 'stop_price', b.stop_price,
           'stop_pct', b.stop_pct, 'avwap_at_trigger', b.avwap_at_trigger, 'cons_high', b.cons_high,
           'cons_days', b.cons_days, 'rule_version', b.rule_version, 'trigger_branch', b.trigger_branch, 'ema20_at_trigger', b.ema20_at_trigger,
           'catalyst', 'bilanco', 'pre_er_pct', round(pe.pct::numeric, 2),
           'pre_er_class', case when pe.pct is null then null when pe.pct > 10 then 'Yükseliş' when pe.pct < -10 then 'Düşüş' else 'Yatay' end,
           'cons_class', case when b.cons_days is null then null when b.cons_days < 5 then 'Kısa' else 'Uzun' end,
           'gap_class', case when b.gap_pct is null then null when b.gap_pct < 0.05 then 'lt5' when b.gap_pct <= 0.10 then '5to10' else 'gt10' end)
  from swing_pecbo_raw b join symbols s on s.id = b.symbol_id
  left join lateral (
    select ((max(x.ac) filter (where x.rn = 1) / nullif(max(x.ac) filter (where x.rn = 64), 0) - 1) * 100)::numeric as pct
    from (select p.adj_close as ac, row_number() over (order by p.date desc) as rn
          from daily_bars p where p.symbol_id = b.symbol_id and p.date < b.gap_date order by p.date desc limit 64) x
  ) pe on true
  where b.rule_version = v_pe_ver
  on conflict (setup, exchange, code, event_date) do update
    set symbol_id = excluded.symbol_id, trigger_date = excluded.trigger_date,
        params = excluded.params || case
          when ce.trigger_date is distinct from excluded.trigger_date and exists (select 1 from swing_labels l where l.event_id = ce.id)
            then jsonb_build_object('trigger_changed', true, 'prev_trigger_date', ce.trigger_date)
          else '{}'::jsonb end;

  create temp table _stale on commit drop as
  select c.id, c.setup, exists (select 1 from swing_labels l where l.event_id = c.id) as labeled
  from swing_events c
  where (c.setup = 'ATH' and not exists (select 1 from swing_ath_raw a where a.rule_version = v_ath_ver and a.symbol_id = c.symbol_id and a.event_date = c.event_date))
     or (c.setup = 'PECBO' and not exists (select 1 from swing_pecbo_raw b where b.rule_version = v_pe_ver and b.symbol_id = c.symbol_id and b.gap_date = c.event_date));
  update swing_events c set setup = s.setup || '_ESKI' from _stale s where s.id = c.id and s.labeled
    and not exists (select 1 from swing_events x where x.setup = s.setup || '_ESKI' and x.exchange = c.exchange and x.code = c.code and x.event_date = c.event_date);
  get diagnostics v_moved = row_count;
  delete from swing_events c using _stale s where s.id = c.id and not s.labeled;
  get diagnostics v_del = row_count;

  select count(*) filter (where setup='ATH'), count(*) filter (where setup='PECBO') into v_ath, v_pe from swing_events;
  return jsonb_build_object('ath', v_ath, 'pecbo', v_pe, 'moved_labeled', v_moved, 'deleted_unlabeled', v_del);
end $function$;
