CREATE OR REPLACE FUNCTION public.ms_excl(p bigint)
 RETURNS text
 LANGUAGE sql
 STABLE
AS $function$
-- Mid/small dışlama (sabit kural: SPAC, varant, unit, ADR/yabancı dışarıda; ayrıca kapalı uçlu fon, imtiyazlı hisse/borç, right, test sembolü)
-- 2026-11-08: EODHD'de US etiketli yabancı ana borsa hisseleri (Vonovia, Swatch, Polyus...) dışarıda.
--   Kesin yabancı ek (AG, SE, AB, ASA, Oyj, A/S, PCL, KSC...) ya da 6+ harfli ticker: her durumda dışarıda.
--   plc / N.V. / S.A. / "Ordinary Shares": ABD'ye taşınmış şirket olabilir; home_category Domestic ya da US ISIN ise kalır.
--   Kurallardan kaçanlar: ms_manual_excl tablosu.
select case
  when exists (select 1 from ms_manual_excl x where x.code = s.code) then 'elle: '||(select reason from ms_manual_excl x where x.code = s.code)
  when s.name ~* 'test stock' then 'test'
  when f.home_category ilike 'ADR%' then 'ADR'
  when f.home_category in ('CEF','ETD','ETF','FUND') then 'fon'
  when s.code ~ '-(WS|WT|W)' or s.name ~* '\mwarrants?\M|\mwt exp\M' then 'varant'
  when s.code ~ '-(U|UN)$' or s.name ~* '\munits?\M' then 'unit'
  when s.code ~ '-(R|RT)$' or s.name ~* '\mrights?\M' then 'right'
  when s.code ~ '-P' or s.name ~* '(\d+(\.\d+)?\s*%|\mpreferred\M|\mpfd\M|\mfixed[- ]to[- ]floating\M|\mfixed rate\M|\mnotes? due\M|\mdebentures?\M|\mcapital trust\M|\mNT \d)' then 'imtiyazlı/borç'
  when exists (select 1 from sec_sic c where c.cik = nullif(f.cik,'')::bigint and c.sic = 6770) then 'SPAC'
  when f.symbol_id is null and s.name ~* '\macquisition (corp|corporation|co|company|inc|ltd|limited|holdings)\M' then 'SPAC (isim)'
  when regexp_replace(s.code, '(_old\d*|_pre\d+|\d+)$', '') !~ '^[A-Z]{1,5}(-[A-Z]{1,2})?$' then 'yabancı (ticker)'
  when s.name ~* '(\mADRs?\M|\mADS\M|depositary|\(foreign\)|aktiengesellschaft|public joint stock|\masa$|\mag$|\mag [ab]$|\msa esp$|\mse$|\mspa$|\mab$|\moyj( [ab])?$|\ma/s$|\mkscc?$|\mkpsc$|\mpcl$|\msab de cv$|\mtbk$|\mparticip|^koninklijke)' then 'yabancı (isim)'
  when s.name ~* '(ordinary sh|\mplc$|\mn\.?v\.?$|\ms\.?a\.?$)' and coalesce(f.home_category,'') <> 'Domestic' and coalesce(f.isin, s.extra->>'isin', '') not like 'US%' then 'yabancı (isim)'
  when f.symbol_id is null and s.name ~* '(\mfunds?\M|\mmunicipals?\M|\mincome trust\M|\mterm trust\M|\mmuni\M|\metf\M|\mclosed[- ]end\M)' then 'fon (isim)'
end
from symbols s left join fund_snapshot f on f.symbol_id = s.id where s.id = p $function$;
