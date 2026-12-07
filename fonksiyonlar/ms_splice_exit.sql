CREATE OR REPLACE FUNCTION public.ms_splice_exit()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
-- 2026-11-14: split kaydı olmadan (±10 gün) düzeltilmiş kapanış bir günde 10 katın üstüne çıkarsa (iflas sonrası eski hisse iptal, yeni hisse aynı seride) hisse önceki işlem günü evrenden çıkar. Sıçramalar ms_splice_jumps'ta (ms_splice_jumps_fill).
declare n int;
begin
  with f as (select u.year, u.symbol_id, min(j.prev_d) d from universe_ms2 u join ms_splice_jumps j on j.symbol_id=u.symbol_id and j.date>u.rank_date and j.date<=u.rank_date+400 group by 1,2)
  update universe_ms2 u set cikis = f.d from f where f.year=u.year and f.symbol_id=u.symbol_id and (u.cikis is null or f.d < u.cikis);
  get diagnostics n=row_count; return n;
end $function$;
