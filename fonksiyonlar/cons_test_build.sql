CREATE OR REPLACE FUNCTION public.cons_test_build()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Test 75/78 olayları: cons_series(60, 4×ATR, 2 test; kırılım bandın 1 ATR dışında kapanış) ile tüm S&P hisseleri
declare s record; a jsonb; n int; k int; st int; rec jsonb;
begin
  for s in select distinct symbol_id id from sp500_periods where symbol_id is not null and symbol_id not in (select distinct symbol_id from cons_ev) loop
    a := cons_series(s.id, 60, 4, 2); n := coalesce(jsonb_array_length(a), 0);
    insert into cons_ev(symbol_id) values (s.id);
    st := null;
    for k in 0 .. n - 1 loop
      rec := a->k;
      if rec->>7 = 'start' then st := k; end if;
      if st is not null and k = st + 59 then
        insert into cons_ev values (s.id, (a->st->>0)::date, (rec->>0)::date, (rec->>4)::float8, (rec->>5)::float8, (rec->>6)::float8, null, null, (a->st->>11)::float8, a->st->>12);
      end if;
      if rec->>7 in ('up','down') and st is not null then
        update cons_ev set brk_d = (rec->>0)::date, dir = rec->>7 where symbol_id = s.id and start_d = (a->st->>0)::date;
        st := null;
      end if;
    end loop;
  end loop;
  drop table if exists cons_e2;
  create table cons_e2 as
  select e.*, case when e.det_d < '2017-01-01' then 'ana' else 'kontrol' end per,
   case when e.brk_d is not null and e.brk_d <= e.det_d + 365 then e.dir else 'yok' end res
  from cons_ev e where e.start_d is not null and e.det_d >= '2003-09-08'
   and exists (select 1 from sp500_periods p where p.symbol_id=e.symbol_id and e.det_d between p.date_from and coalesce(p.date_to,'2099-01-01'));
  insert into runner_settings(key,value) values ('consev_done', now()::text) on conflict (key) do update set value = excluded.value;
end $function$;
