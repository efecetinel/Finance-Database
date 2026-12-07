CREATE OR REPLACE FUNCTION public.cons_base_build()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare e record; s bigint; c0 float8; r record; k int;
begin
  perform setseed(0.42);
  for e in select * from cons_e2 order by symbol_id, det_d loop
    c0 := null; k := 0;
    while c0 is null and k < 5 loop
      select p.symbol_id into s from sp500_periods p where e.det_d between p.date_from and coalesce(p.date_to,'2099-01-01') and p.symbol_id is not null and p.symbol_id <> e.symbol_id order by random() limit 1;
      select b.close*coalesce(b.adj_factor,1) into c0 from daily_bars b where b.symbol_id = s and b.date = e.det_d and b.close > 0;
      k := k + 1;
    end loop;
    if c0 is null then continue; end if;
    select b.date dt, case when b.close*coalesce(b.adj_factor,1) >= c0*e.top/e.c_det then 'up' else 'down' end d into r
      from daily_bars b where b.symbol_id = s and b.date > e.det_d and b.date <= e.det_d + 365
       and (b.close*coalesce(b.adj_factor,1) >= c0*e.top/e.c_det or b.close*coalesce(b.adj_factor,1) <= c0*e.bot/e.c_det) order by b.date limit 1;
    insert into cons_base values (e.symbol_id, e.det_d, e.per, e.res, s, c0, r.dt, r.d);
  end loop;
  insert into runner_settings(key,value) values ('consbase_done', now()::text) on conflict (key) do update set value = excluded.value;
end $function$;
