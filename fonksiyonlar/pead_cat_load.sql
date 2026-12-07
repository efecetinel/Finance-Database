CREATE OR REPLACE FUNCTION public.pead_cat_load(p_tier text, p_setup integer)
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 delete from catalog_events where setup_id=p_setup;
 insert into catalog_events(setup_id,src_table,src_id,symbol_id,code,exchange,event_time,trigger_time,side,entry,ret_5,ret_20,ret_60,year,size_bucket,label,extra,ret_pct)
 select p_setup, 'pead_c', c.id, e.symbol_id, s.code, s.exchange, (c.d0::timestamp + interval '21 hours') at time zone 'UTC', null, 'long', b.open,
   c.car[least(4,array_length(c.car,1))], c.car[least(19,array_length(c.car,1))], c.car[least(59,array_length(c.car,1))],
   extract(year from c.d0)::int, initcap(p_tier),
   case when coalesce(t28.sig,t29.sig,t30.sig) then 'sinyal' end,
   jsonb_strip_nulls(jsonb_build_object('_bm',c.bm,'_gq',c.q_gap::text,'_sq',c.q_sue::text,
     'EPS', case c.bm when 'beat' then 'Beat' when 'miss' then 'Miss' else 'Eşit' end,
     'Gerçekleşen / beklenen EPS', coalesce(e.eps_actual::text,'—')||' / '||coalesce(e.eps_estimate::text,'—'),
     'Gap', tlp(c.gap), 'Açıklama tepkisi (grup üstü)', tlp(c.ear),
     'Sürpriz beşlisi', c.q_sue, 'Gap beşlisi', c.q_gap, 'Tepki beşlisi', c.q_ear,
     'Test sinyali', case when coalesce(t28.sig,t29.sig,t30.sig) then 'Evet' end)),
   c.car[least(59,array_length(c.car,1))]
 from pead_c c join pead_ev e on e.id=c.id join symbols s on s.id=e.symbol_id
 left join daily_bars b on b.symbol_id=e.symbol_id and b.date=c.d0
 left join t150_tr2 t28 on p_tier='micro' and t28.id=c.id
 left join t151_tr2 t29 on p_tier='small' and t29.id=c.id
 left join t152_tr2 t30 on p_tier='mid' and t30.id=c.id
 where c.tier=p_tier;
 insert into catalog_cache(setup_id, summary, stats, refreshed_at)
 select p_setup,
  (select jsonb_build_object('n',count(*),'id',p_setup,'first_time',min(event_time),'last_time',max(event_time)) from catalog_events where setup_id=p_setup),
  jsonb_build_object(
   'genel', (select jsonb_agg(x) from (select 'Tümü' grp, count(*) n, avg((ret_pct>0)::int) win, percentile_cont(0.5) within group (order by ret_pct) med,
      avg(ret_pct) filter (where ret_pct>0) avg_win, avg(ret_pct) filter (where ret_pct<=0) avg_loss,
      sum(ret_pct) filter (where ret_pct>0)/nullif(-sum(ret_pct) filter (where ret_pct<0),0) profit_factor, avg(ret_pct) expectancy
      from catalog_events where setup_id=p_setup
      union all select 'Test sinyali', count(*), avg((ret_pct>0)::int), percentile_cont(0.5) within group (order by ret_pct),
      avg(ret_pct) filter (where ret_pct>0), avg(ret_pct) filter (where ret_pct<=0), sum(ret_pct) filter (where ret_pct>0)/nullif(-sum(ret_pct) filter (where ret_pct<0),0), avg(ret_pct)
      from catalog_events where setup_id=p_setup and label='sinyal') x),
   'yil', (select jsonb_agg(x order by grp) from (select year grp, count(*) n, avg((ret_pct>0)::int) win, percentile_cont(0.5) within group (order by ret_pct) med,
      avg(ret_pct) filter (where ret_pct>0) avg_win, avg(ret_pct) filter (where ret_pct<=0) avg_loss,
      sum(ret_pct) filter (where ret_pct>0)/nullif(-sum(ret_pct) filter (where ret_pct<0),0) profit_factor, avg(ret_pct) expectancy
      from catalog_events where setup_id=p_setup group by year) x),
   'buyukluk','[]'::jsonb, 'yon','[]'::jsonb), now()
 on conflict (setup_id) do update set summary=excluded.summary, stats=excluded.stats, refreshed_at=now();
 insert into runner_settings(key,value,updated_at) values('pead_cat_'||p_tier,now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $function$;
