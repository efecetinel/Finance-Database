CREATE OR REPLACE PROCEDURE public.cat_build_all()
 LANGUAGE plpgsql
AS $procedure$
declare r record; k int := 0;
begin
  set statement_timeout = 0;
  for r in select s.id, y.code='SPY' spy from (select distinct symbol_id id from sp500_periods union select id from symbols where code='SPY' and exchange='US') s join symbols y on y.id=s.id
           where not exists (select 1 from cat_build_done d where d.symbol_id=s.id) loop
    begin
      perform cat_build_sym(r.id, r.spy);
      insert into cat_build_done values (r.id, null) on conflict do nothing;
    exception when others then
      insert into cat_build_done values (r.id, sqlerrm) on conflict do nothing;
    end;
    k := k + 1; if k % 10 = 0 then commit; end if;
  end loop;
  insert into runner_settings(key,value) values ('catbuild_done', now()::text) on conflict (key) do update set value=excluded.value;
  perform cron.unschedule('catbuild3');
  commit;
end $procedure$;
