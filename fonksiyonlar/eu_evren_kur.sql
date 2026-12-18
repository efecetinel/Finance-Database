CREATE OR REPLACE FUNCTION public.eu_evren_kur()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
-- tradelab#56: eu_aday adaylarından nihai evren. karar = 'al' ya da 'cikar' (neden yazılır). Veri silmez.
-- Sınıf (A/B pay) tekrarı fiyat indikten sonra nominal hacimle ayrıca ayıklanır.
begin
  update public.eu_aday a set karar = 'al', neden = case when a.neden = 'ek_yabanci_isin_ana' then a.neden end,
    isin = coalesce(a.isin, nullif(a.fund->>'General::ISIN','NA'));
  -- 1) EODHD türü adi hisse değil
  update public.eu_aday set karar='cikar', neden='tur: '||(fund->>'General::Type')
   where fund ? 'General::Type' and fund->>'General::Type' <> 'Common Stock';
  -- 2) adi hisse olmayan kotasyonlar (imtiyazlı, tahvil, varant, ikinci işlem hattı)
  update public.eu_aday set karar='cikar', neden='adi_hisse_degil'
   where karar='al' and (ad ~* '(\m\d+(\.\d+)? ?%|\mCULS\M|\mWAR\d*\M|Warrant|\mLINIE\M|Genuss|\mPfd\M|\mPref|\mConv(ertible)?\M|\mBonds?\M|\mNotes?\M|\mTO ?\d+\M|\mBTA\M|\mRights?\M)'
                         or kod ~ '-(TO|BTA|BTU|TR|UR|IL)\d*$');
  -- 3) yatırım ortaklığı / fon / REIT / SPAC
  update public.eu_aday set karar='cikar', neden='fon_reit_spac'
   where karar='al' and (
     coalesce(fund->>'General::Industry','') ~* 'REIT' or coalesce(fund->>'General::GicIndustry','') ~* 'Real Estate Investment Trust'
     or fund->>'General::Industry' = 'Shell Companies'
     or ad ~* '(SOCIMI|SICAV|\mSIIQ\M|\mREIT\M|\mVCT\M|Venture Capital Trust|Acquisition Corp|Acquisition Co\M|Acquisition Company|\mSPAC\M)' or (ad ~* '\mFunds?\M' and ad !~* '(Management|Holdings|Group)')
     or (ad_fon_benzeri and ad !~* '(Management|Holdings|Group)' and (coalesce(fund->>'General::Industry','NA') in ('NA','','Asset Management','Capital Markets','Other') or fund->>'General::Industry' ~* 'Asset Management|Closed-End'))
     or (borsa='LSE' and fund->>'General::Industry' ~* 'Asset Management|Closed-End'
         and ad ~* '(Trust|Fund|Investment|Investors|Income|Ventures|Opportunit|Emerging|Smaller|Equity|Global|Asia|Europe|Japan|China|India|Frontier|Growth|Private Equity)'
         and ad !~* '(Management|Holdings|Group)'));
  -- 4) ISIN ülkesi ana borsa ülkesi değil (ek_yabanci_isin_ana olanlar: ISIN ülkesinin kendi borsası bizde yok, en uygun borsa seçildi)
  update public.eu_aday a set karar='cikar', neden='isin_yabanci'
   where karar='al' and coalesce(neden,'') <> 'ek_yabanci_isin_ana' and isin is not null and not (left(isin,2) = any (case borsa
     when 'LSE' then '{GB,JE,GG,IM,IE,BM,KY,VG,CY,MT,GI,LU,CW,PA}'::text[]
     when 'XETRA' then '{DE,LU,IE,JE,GG,BM,KY,VG,CY,MT,LI}'::text[] when 'PA' then '{FR,LU,IE,JE,GG,BM,KY,VG,CY,MT,MC}'::text[]
     when 'AS' then '{NL,LU,IE,JE,GG,BM,KY,VG,CY,MT,CW}'::text[] when 'MI' then '{IT,LU,IE,JE,GG,BM,KY,VG,CY,MT}'::text[]
     when 'MC' then '{ES,LU,IE,JE,GG,BM,KY,VG,CY,MT}'::text[] when 'SW' then '{CH,LI,LU,IE,JE,GG,BM,KY,VG,CY,MT}'::text[]
     else '{SE,LU,IE,JE,GG,BM,KY,VG,CY,MT}'::text[] end));
  -- 5) ISIN'siz: şirket türü eki başka ülkeye ait (Inc, Corp, plc, S.p.A, N.V., AB, ASA, Oyj, A/S, AG, GmbH, KGaA, Ltd)
  update public.eu_aday set karar='cikar', neden='yabanci_sirket_turu'
   where karar='al' and isin is null and (
        ad ~* '(\mInc\M|\mCorp(oration)?\M|\mIncorporated\M|\mLLC\M|\mASA\M|\mOyj\M|\mA/S\M)'
     or (borsa <> 'LSE' and ad ~* '\m(plc|p\.l\.c)\M')
     or (borsa not in ('LSE','SW') and ad ~* '\m(Ltd|Limited)\M')
     or (borsa <> 'MI' and ad ~* '\m(S\.?p\.?A)\M')
     or (borsa not in ('AS','PA') and ad ~* '\mN\.?V\M')
     or (borsa <> 'ST' and ad ~* '\m(AB|publ)\M')
     or (borsa not in ('XETRA','SW') and ad ~* '\m(AG|GmbH|KGaA|Aktiengesellschaft)\M'));
  -- 6) ISIN'siz: aynı adlı ISIN'li başka bir kotasyon ya da ABD şirketi var (aynı borsadaki eski/ikinci hat dahil)
  with e as materialized (select distinct borsa, ticker, public.eu_ad_norm(ad) n from public.eu_aday where isin is not null
                          union select distinct 'US', null, public.eu_ad_norm(name) from public.sh_tickers2),
       a2 as materialized (select ticker, borsa, public.eu_ad_norm(ad) n from public.eu_aday where karar='al' and isin is null),
       h as (select distinct a2.ticker from a2 join e on e.n = a2.n where length(a2.n) >= 4)
  update public.eu_aday a set karar='cikar', neden='ikinci_kotasyon_ad' from h where a.ticker = h.ticker;
  -- 7) aynı ISIN: aktif olan, yoksa ilk
  update public.eu_aday a set karar='cikar', neden='isin_tekrar'
   where karar='al' and isin is not null and exists (select 1 from public.eu_aday b where b.karar='al' and b.isin=a.isin and b.ticker<>a.ticker
     and ((b.durum_liste='a' and a.durum_liste='d') or (b.durum_liste=a.durum_liste and b.ticker < a.ticker)));
  return (select jsonb_object_agg(k, c) from (select case when karar='al' then 'al' else neden end k, count(*) c from public.eu_aday group by 1) x);
end $function$;
