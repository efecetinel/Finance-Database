CREATE OR REPLACE PROCEDURE public.eu_adj_hepsi_p()
 LANGUAGE plpgsql
AS $procedure$
declare r record; n int := 0; t0 timestamptz := clock_timestamp();
begin
  perform set_config('statement_timeout', '0', false);
  for r in select id from public.symbols where market in ('UK hisse','Avrupa hisse') and first_date is not null
           and not coalesce((extra->>'adj_tamam')::boolean, false) order by id loop
    begin perform public.adj_compute(r.id);
      update public.symbols set extra = extra || '{"adj_tamam":true}' where id = r.id;
    exception when others then
      insert into public.veri_log(kapsam, symbol_id, sorun, islem, durum) values ('EU', r.id, 'adj_compute hata', left(sqlerrm,200), 'acik');
    end;
    n := n + 1;
    exit when clock_timestamp() - t0 > interval '95 seconds';
    if n % 100 = 0 then commit; end if;
  end loop;
  commit;
end $procedure$;
