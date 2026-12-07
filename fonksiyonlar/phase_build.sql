CREATE OR REPLACE FUNCTION public.phase_build(p_lim integer DEFAULT 25)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Faz testi (test 66): her varyant × S&P üyesi için haftalık faz ve ileri getiriler; yalnız üyelik haftaları (2003-09-08 sonrası) saklanır
declare v record; s record; a jsonb; m int; c float8[]; d date[]; ph text[]; k int := 0; vv float8;
begin
  for v in select * from phase_variants order by variant loop
    for s in select distinct p.symbol_id id from sp500_periods p where p.symbol_id is not null
             and not exists (select 1 from phase_done x where x.variant=v.variant and x.symbol_id=p.symbol_id) limit p_lim - k loop
      a := phase_series(s.id, v.n, v.conf);
      select array_agg((e->>0)::date order by o), array_agg((e->>4)::float8 order by o), array_agg(e->>7 order by o) into d, c, ph
        from jsonb_array_elements(a) with ordinality x(e,o);
      m := coalesce(array_length(d,1),0);
      if m > 0 then
        insert into phase_weekly(variant, symbol_id, wk, phase, r1, r4, r13, r26, vol13)
        select v.variant, s.id, d[i], ph[i],
          case when i+1<=m then c[i+1]/c[i]-1 end, case when i+4<=m then c[i+4]/c[i]-1 end,
          case when i+13<=m then c[i+13]/c[i]-1 end, case when i+26<=m then c[i+26]/c[i]-1 end,
          case when i+13<=m then (select stddev_samp(c[j+1]/c[j]-1) from generate_series(i, i+12) j) end
        from generate_series(1, m) i
        where d[i] >= '2003-09-08' and c[i] > 0
          and exists (select 1 from sp500_periods p where p.symbol_id=s.id and d[i] between p.date_from and coalesce(p.date_to,'2099-01-01'))
        on conflict do nothing;
      end if;
      insert into phase_done values (v.variant, s.id) on conflict do nothing;
      k := k + 1;
    end loop;
    exit when k >= p_lim;
  end loop;
  return k;
end $function$;
