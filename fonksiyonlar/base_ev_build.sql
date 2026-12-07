CREATE OR REPLACE FUNCTION public.base_ev_build()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Faz I tabanı motoru (base_series 20 hafta, 6 × ATR, 2 test) ile tüm S&P hisselerinin tabanları: rastgele örnek ve test için
declare s record; a jsonb; n int; k int; st int; rec jsonb;
begin
  for s in select distinct symbol_id id from sp500_periods where symbol_id is not null and symbol_id not in (select distinct symbol_id from base_ev) loop
    a := base_series(s.id, 20, 6, 2); n := coalesce(jsonb_array_length(a), 0);
    insert into base_ev(symbol_id) values (s.id);
    st := null;
    for k in 0 .. n - 1 loop
      rec := a->k;
      if rec->>7 = 'start' then st := k; insert into base_ev values (s.id, (rec->>0)::date, null, null, (rec->>9)::float8, rec->>12); end if;
      if rec->>7 in ('up','down') and st is not null then
        update base_ev set end_d = (rec->>0)::date, dir = rec->>7 where symbol_id = s.id and start_d = (a->st->>0)::date; st := null;
      end if;
    end loop;
  end loop;
  insert into runner_settings(key,value) values ('baseev_done', now()::text) on conflict (key) do update set value = excluded.value;
end $function$;
