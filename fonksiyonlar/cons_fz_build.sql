CREATE OR REPLACE FUNCTION public.cons_fz_build()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s record; pw jsonb;
begin
  for s in select distinct symbol_id id from cons_e2 loop
    pw := phase_series(s.id, 2, 2);
    update cons_e2 e set fz = (select t.e->>7 from jsonb_array_elements(pw) t(e) where (t.e->>0)::date < date_trunc('week', e.start_d)::date order by (t.e->>0)::date desc limit 1)
      where e.symbol_id = s.id;
  end loop;
  insert into runner_settings(key,value) values ('consfz_done', now()::text) on conflict (key) do update set value = excluded.value;
end $function$;
