CREATE OR REPLACE FUNCTION public.gz_ebp_collect()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; v_n int := 0; v_yeni int; v_eski jsonb;
begin
  for r in
    select i.id, h.status_code, h.content, h.error_msg
      from public.abd_faiz_istek i join net._http_response h on h.id = i.req and h.created >= i.at - interval '2 minutes'
     where i.durum = 'gonderildi' and i.kaynak = 'fed_ebp'
  loop
    begin
      if r.status_code <> 200 or r.content !~ '^date,gz_spread,ebp' then raise exception 'HTTP % / beklenmeyen içerik', r.status_code; end if;
      create temp table if not exists gz_ebp_tmp (kod text, tarih date, deger real) on commit drop;
      insert into gz_ebp_tmp
        select k.kod, x[1]::date, (case k.kod when 'GZ_SPREAD' then x[2] else x[3] end)::real
          from (select string_to_array(line, ',') x from regexp_split_to_table(r.content, E'\n') line where line ~ '^\d{4}-\d{2}-\d{2},') l,
               (values ('GZ_SPREAD'), ('EBP')) k(kod)
         where (case k.kod when 'GZ_SPREAD' then x[2] else x[3] end) ~ '^-?[0-9]';
      select jsonb_agg(jsonb_build_array(m.series_code, m.date, m.value, t.deger)) into v_eski
        from gz_ebp_tmp t join public.macro_series m on m.series_code = t.kod and m.date = t.tarih
       where abs(m.value - t.deger) > 1e-6;
      with up as (
        insert into public.macro_series as m (series_code, date, value) select kod, tarih, deger from gz_ebp_tmp
        on conflict (series_code, date) do update set value = excluded.value where abs(m.value - excluded.value) > 1e-6
        returning (xmax = 0) yeni)
      select count(*) filter (where yeni) into v_yeni from up;
      if v_eski is not null or v_yeni > 0 then
        insert into public.veri_log (kapsam, sorun, kanit, islem, gerekce, durum)
        values ('macro_series', 'GZ_SPREAD/EBP aylık güncelleme (Fed ebp_csv.csv)',
                jsonb_build_object('yeni_satir', v_yeni, 'revize_sayisi', coalesce(jsonb_array_length(v_eski), 0), 'eski_degerler [kod,tarih,eski,yeni]', v_eski),
                'Yeni aylar eklendi; revize edilen geçmiş değerlerin üzerine yazıldı (eski değerler kanit''ta)', 'Efe 8 Aralık: GZ/EBP revizyonları üzerine yazılır', 'tamam');
      end if;
      insert into public.runner_settings (key, value, updated_at) values ('gz_ebp_son_ay', to_char(current_date, 'YYYY-MM'), now())
        on conflict (key) do update set value = excluded.value, updated_at = now();
      update public.abd_faiz_istek set durum = 'tamam', satir = v_yeni, fark = coalesce(jsonb_array_length(v_eski), 0) where id = r.id;
    exception when others then
      update public.abd_faiz_istek set durum = 'hata', hata = left(coalesce(r.error_msg, sqlerrm), 300) where id = r.id;
    end;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;
