CREATE OR REPLACE PROCEDURE public.ds_gece_p()
 LANGUAGE plpgsql
AS $procedure$
-- tradelab #58: gece işi. Sharadar güncellemesinden sonra cron ile 2 dakikada bir çağrılır; 95 sn sınırlı, iş bitince durur.
declare t0 timestamptz := clock_timestamp(); r record; i int := 0; s jsonb;
begin
  if exists (select 1 from ds_calisma where gun=current_date and sonuc is not null) then return; end if;
  if not exists (select 1 from ds_calisma where gun=current_date) then
    insert into ds_calisma (gun, basla) values (current_date, now());
    insert into ds_kuyruk (permaticker) select distinct permaticker from us_univ where year >= 2024 and tier in ('mid','small','micro') on conflict do nothing;
    commit;
  end if;
  for r in select permaticker from ds_kuyruk where bitti is distinct from current_date order by permaticker loop
    perform ds_hisse_yenile(r.permaticker);
    update ds_kuyruk set bitti=current_date where permaticker=r.permaticker;
    i := i + 1;
    if i % 50 = 0 then commit; end if;
    if clock_timestamp() - t0 > interval '95 seconds' then commit; return; end if;
  end loop;
  commit;
  update ds_calisma set tarama_bitti=now() where gun=current_date; commit;
  perform ds_grup_kur(current_date - 20);
  perform ds_bilanco_kur();
  perform ds_takvim_collect();
  s := ds_sonuc();
  update ds_calisma set sonuc=s where gun=current_date;
  commit;
end $procedure$;
