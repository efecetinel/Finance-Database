CREATE OR REPLACE FUNCTION public.shares_at(p_sym bigint, p_cik bigint, rd date)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE
AS $function$
declare s_sec numeric; s_eod numeric; adj numeric; r numeric;
begin
  -- Hisse adedi kuralı (Efe, 2026-11-12): SEC = rd'ye kadar dosyalanmış, rapor tarihi ≤400 gün önce son 6 değerin medyanı.
  -- EODHD = rd'den önceki en son değer, rd sonrası splitlere göre ham adede çevrilir. İkisi 2 kattan fazla ayrışırsa:
  -- oran ~1000 ya da ~1/1000 ise SEC 1000'e göre düzeltilir, değilse EODHD kullanılır (ADR/sınıf farkı). Biri yoksa diğeri.
  select percentile_cont(0.5) within group (order by shares) into s_sec from (
    select shares from (select shares, filed, d from sec_cc_shares where cik=lpad(p_cik::text,10,'0') union all select shares, filed, d from sec_wa_shares where cik=lpad(p_cik::text,10,'0')) s
    where s.filed<=rd and s.d>=rd-400 and s.shares>0 order by s.filed desc, s.d desc limit 6) z;
  select h.shares into s_eod from shares_history h where h.symbol_id=p_sym and h.date<=rd and h.date>=rd-400 and h.shares>0 order by h.date desc limit 1;
  if s_eod is not null then
    select coalesce(exp(sum(ln(factor))),1) into adj from corp_splits where symbol_id=p_sym and kind='split' and date>rd and factor>0;
    s_eod := s_eod / adj;
  end if;
  if s_sec is null then return s_eod; end if;
  if s_eod is null then return s_sec; end if;
  r := s_sec / s_eod;
  if r between 0.5 and 2 then return s_sec; end if;
  if r between 500 and 2000 then return s_sec/1000; end if;
  if r between 0.0005 and 0.002 then return s_sec*1000; end if;
  return s_eod;
end $function$;
