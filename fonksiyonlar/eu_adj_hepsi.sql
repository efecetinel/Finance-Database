CREATE OR REPLACE FUNCTION public.eu_adj_hepsi()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare r record; n int := 0; e int := 0;
begin
  for r in select id from public.symbols where market in ('UK hisse','Avrupa hisse') and first_date is not null loop
    begin perform public.adj_compute(r.id); n := n + 1;
    exception when others then e := e + 1;
      insert into public.veri_log(kapsam, symbol_id, sorun, islem, durum) values ('EU', r.id, 'adj_compute hata', left(sqlerrm,200), 'acik');
    end;
  end loop;
  return jsonb_build_object('ok', n, 'hata', e);
end $function$;
