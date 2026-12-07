CREATE OR REPLACE FUNCTION public.news_classify(t text, earn boolean)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
-- Haber türü (anahtar kelime, öncelik sırasıyla). t = günün başlıkları (küçük harf, birleşik). earn = bilanço tarihi (eps_hist) gün-1..gün.
-- 2026-11-09 (Efe): "ürün/onay/sözleşme" üçe bölündü: ilaç/klinik, sözleşme/ortaklık, yeni ürün/talep. Fiyatlama elle etiketlenir.
select case
  when t ~ '(acqui|merger|buyout|takeover|tender offer|to buy [a-z]|bid for|bids for|agrees to sell|to be bought|being bought|deal to buy|all-stock deal|go private|approach to|sale of|exploring (a )?sale|strategic alternatives|spin.?off|divest)' then 'satın alma/satış'
  when t ~ '(13d|activist|starboard|elliott|icahn|board shake|proxy fight)' then 'aktivist'
  when earn or t ~ '(earnings|results|q[1-4] |quarter|eps|revenue beat|revenue miss|profit|sales (rise|fall|beat|miss))' then 'bilanço'
  when t ~ '(guidance|outlook|forecast|preannounc|warns|cuts .*view|raises .*view|lowers .*view)' then 'beklenti'
  when t ~ '(upgrade|downgrade|price target|initiat|turns bearish|turns bullish|bullish call|bearish call|outperform|underperform|overweight|underweight|cut to (sell|neutral|hold)|raised to (buy|outperform|overweight)|to (buy|sell|neutral) at )' then 'analist'
  when t ~ '(fda|approval|approved|clinical|trial data|phase [1234]|study)' then 'ilaç/klinik'
  when t ~ '(contract|wins order|orders for|partnership|partners with|carriage|deal with|agreement with)' then 'sözleşme/ortaklık'
  when t ~ '(launch|unveil|new product|patent|subscribers)' then 'yeni ürün/talep'
  when t ~ '(lawsuit|probe|investigation|subpoena| sec |doj|antitrust|fine[ds]? |court|verdict|recall|regulator|ban |wildfire|bankrupt|hack|breach)' then 'hukuk/regülasyon'
  when t ~ '(ceo (steps|resign|depart|to leave|out)|names new ceo|new ceo|chief executive|cfo (steps|resign))' then 'yönetim'
  when t ~ '(tariff|trade war|china trade|fed |interest rate|oil|saudi|shutdown|sector|stocks (rally|slump|surge|fall|tumble|sell off|plunge|jump|soar|drop)|chip stocks|semiconductor|software stocks|tech stocks|bank stocks)' then 'sektör/makro'
  else 'diğer' end $function$;
