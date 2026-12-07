CREATE OR REPLACE FUNCTION public.catalog_label_put(p_code text, p_symbol bigint, p_start date, p_label text, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- 2026-11-11: tek işaret 'gecersiz' + not; p_label null = işareti kaldır. Eski 'dogru' satırları duruyor (arayüzde gösterilmez).
  if p_label is null then delete from catalog_label where code=p_code and symbol_id=p_symbol and start_d=p_start; return; end if;
  insert into catalog_label (code, symbol_id, start_d, label, note) values (p_code, p_symbol, p_start, p_label, nullif(trim(p_note),''))
  on conflict (code, symbol_id, start_d) do update set label = excluded.label, note = excluded.note, labeled_at = now();
end $function$;
