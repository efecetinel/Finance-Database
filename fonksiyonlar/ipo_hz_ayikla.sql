CREATE OR REPLACE FUNCTION public.ipo_hz_ayikla(p_html text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
declare t text := regexp_replace(regexp_replace(coalesce(p_html,''), '<[^>]+>', ' ', 'g'), '\s+', ' ', 'g');
  m text[]; v jsonb := '{}';
  ay constant jsonb := '{"ocak":1,"şubat":2,"mart":3,"nisan":4,"mayıs":5,"haziran":6,"temmuz":7,"ağustos":8,"eylül":9,"ekim":10,"kasım":11,"aralık":12}';
begin
  m := regexp_match(t, 'Halka Arz Fiyatı/Aralığı : ([0-9.]+,[0-9]+|[0-9.]+) - ([0-9.]+,[0-9]+|[0-9.]+) TL');
  if m is not null then
    v := v || jsonb_build_object('fiyat_alt', replace(replace(m[1],'.',''),',','.')::numeric, 'fiyat_ust', replace(replace(m[2],'.',''),',','.')::numeric);
  else
    m := regexp_match(t, 'Halka Arz Fiyatı/Aralığı : ([0-9.]+,[0-9]+|[0-9.]+) TL');
    if m is not null then v := v || jsonb_build_object('fiyat', replace(replace(m[1],'.',''),',','.')::numeric); end if;
  end if;
  m := regexp_match(t, ' Pay : ([0-9.]+) Lot');
  if m is not null then v := v || jsonb_build_object('pay', replace(m[1],'.','')::numeric); end if;
  m := regexp_match(t, 'Bist Kodu : ([A-Z0-9]{3,6})');
  if m is not null then v := v || jsonb_build_object('kod', m[1]); end if;
  m := regexp_match(t, 'Pazar : (Yıldız Pazar|Ana Pazar|Alt Pazar|Gelişen İşletmeler Pazarı|Yakın İzleme Pazarı)');
  if m is not null then v := v || jsonb_build_object('pazar', m[1]); end if;
  m := regexp_match(t, 'Bist İlk İşlem Tarihi : ([0-9]{1,2}) ([A-Za-zÇĞİÖŞÜçğıöşü]+) ([0-9]{4})');
  if m is not null then v := v || jsonb_build_object('ilk_islem', make_date(m[3]::int, (ay->>lower(m[2]))::int, m[1]::int)); end if;
  m := regexp_match(t, 'Halka Arz Tarihi : ([^:]{1,40}) (Halka Arz Fiyatı|Fiili Dolaşım)');
  if m is not null then v := v || jsonb_build_object('arz_tarihi_metin', btrim(m[1])); end if;
  if t ~ 'Halka Arz Tarihi : [^:]{0,40}Kısmi Bölünme' then v := v || '{"bolunme":true}'; end if;
  return v;
end $function$;
