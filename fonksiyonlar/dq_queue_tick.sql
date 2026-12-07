CREATE OR REPLACE FUNCTION public.dq_queue_tick(n integer DEFAULT 40)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; k int := 0;
begin
  perform set_config('statement_timeout','0',true);
  for r in select symbol_id from _dq_queue limit n loop
    begin
      perform dq_run_all(r.symbol_id::int);
    exception when others then insert into _dq_err values (r.symbol_id, sqlerrm);
    end;
    delete from _dq_queue where symbol_id=r.symbol_id; k := k+1;
  end loop;
  return k;
end $function$;
