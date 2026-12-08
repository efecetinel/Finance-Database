CREATE OR REPLACE FUNCTION public.abd_faiz_collect()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; v_n int := 0; v_satir int; v_fark jsonb;
begin
  for r in
    select i.id, i.kaynak, h.status_code, h.content, h.error_msg
      from public.abd_faiz_istek i join net._http_response h on h.id = i.req and h.created >= i.at - interval '2 minutes'
     where i.durum = 'gonderildi' and i.kaynak <> 'fed_ebp'
  loop
    begin
      if r.status_code <> 200 then raise exception 'HTTP %', r.status_code; end if;
      with p as (select * from public.abd_faiz_parse(r.kaynak, r.content)),
      fk as (select jsonb_agg(jsonb_build_array(p.kod, p.tarih, m.value, p.deger)) j
               from p join public.macro_series m on m.series_code = p.kod and m.date = p.tarih
              where abs(m.value - p.deger) > 0.0001),
      ins as (insert into public.macro_series (series_code, date, value) select kod, tarih, deger from p
              on conflict (series_code, date) do nothing returning 1)
      select (select count(*) from ins), (select j from fk) into v_satir, v_fark;
      if v_fark is not null then
        insert into public.veri_log (kapsam, sorun, kanit, islem, gerekce, durum)
        values ('macro_series', 'Gece işi: kaynakta geçmiş değer farklı (' || r.kaynak || ')', jsonb_build_object('farklar [kod,tarih,mevcut,kaynak]', v_fark),
                'Üzerine yazılmadı', 'abd_faiz_collect kuralı (Efe 8 Aralık)', 'incelenecek');
      end if;
      update public.abd_faiz_istek set durum = 'tamam', satir = v_satir, fark = coalesce(jsonb_array_length(v_fark), 0) where id = r.id;
    exception when others then
      update public.abd_faiz_istek set durum = 'hata', hata = left(coalesce(r.error_msg, sqlerrm), 300) where id = r.id;
    end;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;
