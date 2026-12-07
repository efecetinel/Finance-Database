CREATE OR REPLACE FUNCTION public.pl_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; n int := 0; t0 timestamptz := clock_timestamp();
begin
  -- 2026-11-12: paralel cron'lar için skip locked; 75 sn dolunca dur (zaman aşımı tüm partiyi geri alıyordu)
  for r in select symbol_id from pl_q where not done limit 40 for update skip locked loop
    exit when clock_timestamp() - t0 > interval '75 seconds';
    begin perform post_load(r.symbol_id); update pl_q set done=true where symbol_id=r.symbol_id;
    exception when others then update pl_q set done=true, err=left(sqlerrm,200) where symbol_id=r.symbol_id; end;
    n := n+1;
  end loop;
  return n;
end $function$;
