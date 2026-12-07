CREATE OR REPLACE PROCEDURE public.cuph_build_all()
 LANGUAGE plpgsql
AS $procedure$
declare r record; k int := 0; res jsonb;
begin
  set statement_timeout = 0;
  for r in select distinct symbol_id id from sp500_periods s where not exists (select 1 from cuph_build_done d where d.symbol_id=s.symbol_id) loop
    begin
      res := cuph_series(r.id, 12, 1.4);
      delete from cuph_ev where symbol_id=r.id;
      insert into cuph_ev(symbol_id, start_d, break_d, dep, hdep, pre, in_sp)
      with x as (select (e->>0)::date t, e->>7 ev, (e->>8)::int bx, (e->>9)::numeric dep, (e->>11)::numeric hd, (e->>12)::numeric pre from jsonb_array_elements(res) e),
      s as (select bx, t start_d, dep, hd, pre from x where ev='start'),
      u as (select x.t, (select max(bx) from x x2 where x2.t < x.t) bx from x where ev='up')
      select r.id, s.start_d, u.t, s.dep, s.hd, s.pre,
        exists (select 1 from sp500_periods m where m.symbol_id=r.id and u.t between m.date_from and coalesce(m.date_to,'2099-01-01'))
      from s join u on u.bx=s.bx;
      insert into cuph_build_done values (r.id, null) on conflict do nothing;
    exception when others then insert into cuph_build_done values (r.id, sqlerrm) on conflict do nothing;
    end;
    k := k + 1; if k % 10 = 0 then commit; end if;
  end loop;
  perform cron.unschedule('cuphbuild');
  commit;
end $procedure$;
