CREATE OR REPLACE FUNCTION public.spf_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare r record; v_n int; n_var int := 0; n_yok int := 0; n_err int := 0;
begin
  for r in select q.cik, q.permaticker, h.status_code, h.content, h.error_msg
           from sec_public_float_istek q join net._http_response h on h.id = q.req and h.created >= q.at - interval '2 minutes'
           where q.durum = 'gonderildi' loop
    begin
      if r.status_code = 200 and left(r.content,1) = '{' then
        insert into sec_public_float(cik, permaticker, end_date, val_usd, accn, form, fy, fp, filed, frame, alindi)
        select r.cik, r.permaticker, (e->>'end')::date, (e->>'val')::numeric, e->>'accn', e->>'form',
               (e->>'fy')::int, e->>'fp', (e->>'filed')::date, e->>'frame', now()
        from jsonb_array_elements(case when jsonb_typeof(r.content::jsonb->'units'->'USD')='array'
                                       then r.content::jsonb->'units'->'USD' else '[]'::jsonb end) e
        on conflict (cik, accn, end_date) do update set val_usd = excluded.val_usd, form = excluded.form, fy = excluded.fy,
          fp = excluded.fp, filed = excluded.filed, frame = excluded.frame, permaticker = excluded.permaticker, alindi = now();
        get diagnostics v_n = row_count;
        insert into sec_public_float_durum values (r.cik, case when v_n > 0 then 'veri_var' else 'veri_yok' end, v_n, now())
          on conflict (cik) do update set durum = excluded.durum, satir = excluded.satir, alindi = now();
        update sec_public_float_istek set durum = 'bitti' where cik = r.cik;
        if v_n > 0 then n_var := n_var + 1; else n_yok := n_yok + 1; end if;
      elsif r.status_code = 404 then
        insert into sec_public_float_durum values (r.cik, 'veri_yok', 0, now())
          on conflict (cik) do update set durum = 'veri_yok', satir = 0, alindi = now();
        update sec_public_float_istek set durum = 'bitti' where cik = r.cik;
        n_yok := n_yok + 1;
      else
        update sec_public_float_istek set durum = 'hata', hata = coalesce(r.status_code::text,'')||' '||coalesce(left(r.error_msg,80),'') where cik = r.cik;
        n_err := n_err + 1;
      end if;
    exception when others then
      update sec_public_float_istek set durum = 'hata', hata = left(sqlerrm,200) where cik = r.cik;
      n_err := n_err + 1;
    end;
  end loop;
  return jsonb_build_object('veri_var', n_var, 'veri_yok', n_yok, 'hata', n_err,
    'kalan', (select count(*) from sec_public_float_istek where durum in ('bekliyor','gonderildi')));
end $function$;
