CREATE OR REPLACE FUNCTION public.abd_faiz_collect()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
-- Revizyon kuralı: kaynakta geçmiş değer farklıysa üzerine yazılmaz, veri_log'a "incelenecek" düşer.
-- İstisna (Efe, 9 Aralık 2026): fred:ICSA ve fred:PERMIT her yayında revize edilir → üzerine yazılır, eski değer veri_log'a.
declare r record; v_n int := 0; v_satir int; v_fark jsonb; v_yaz boolean;
begin
  for r in
    select i.id, i.kaynak, h.status_code, h.content, h.error_msg
      from public.abd_faiz_istek i join net._http_response h on h.id = i.req and h.created >= i.at - interval '2 minutes'
     where i.durum = 'gonderildi' and i.kaynak <> 'fed_ebp'
  loop
    begin
      if r.status_code <> 200 then raise exception 'HTTP %', r.status_code; end if;
      v_yaz := r.kaynak in ('fred:ICSA','fred:PERMIT');
      with p as (select * from public.abd_faiz_parse(r.kaynak, r.content)),
      fk as (select jsonb_agg(jsonb_build_array(p.kod, p.tarih, m.value, p.deger)) j
               from p join public.macro_series m on m.series_code = p.kod and m.date = p.tarih
              where abs(m.value - p.deger) > 0.0001),
      upd as (update public.macro_series m set value = p.deger from p
               where v_yaz and m.series_code = p.kod and m.date = p.tarih and abs(m.value - p.deger) > 0.0001 returning 1),
      ins as (insert into public.macro_series (series_code, date, value) select kod, tarih, deger from p
              on conflict (series_code, date) do nothing returning 1)
      select (select count(*) from ins), (select j from fk) into v_satir, v_fark;
      if v_fark is not null then
        insert into public.veri_log (kapsam, sorun, kanit, islem, gerekce, durum)
        values ('macro_series',
                case when v_yaz then 'Gece işi: revizyon yazıldı (' else 'Gece işi: kaynakta geçmiş değer farklı (' end || r.kaynak || ')',
                jsonb_build_object('farklar [kod,tarih,mevcut,kaynak]', v_fark),
                case when v_yaz then 'Üzerine yazıldı (eski değer kanıtta)' else 'Üzerine yazılmadı' end,
                case when v_yaz then 'abd_faiz_collect istisnası (Efe 9 Aralık)' else 'abd_faiz_collect kuralı (Efe 8 Aralık)' end,
                case when v_yaz then 'tamam' else 'incelenecek' end);
      end if;
      update public.abd_faiz_istek set durum = 'tamam', satir = v_satir, fark = coalesce(jsonb_array_length(v_fark), 0) where id = r.id;
    exception when others then
      update public.abd_faiz_istek set durum = 'hata', hata = left(coalesce(r.error_msg, sqlerrm), 300) where id = r.id;
    end;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;
