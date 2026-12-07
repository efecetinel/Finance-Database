CREATE OR REPLACE FUNCTION public.sec_fill()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int;
begin
  perform set_config('statement_timeout','0',true);
  update fin_q q set filing_date = m.fd, filing_src = 'sec'
  from (select q2.symbol_id, q2.freq, q2.period, min(s.filing_date) fd
        from fin_q q2 join fund_snapshot f on f.symbol_id=q2.symbol_id
        join sec_filings s on s.cik=f.cik and s.report_date between q2.period-10 and q2.period+10
          and (q2.freq='q' or s.form like '10-K%')
        where q2.filing_date is null group by 1,2,3) m
  where q.symbol_id=m.symbol_id and q.freq=m.freq and q.period=m.period;
  get diagnostics n = row_count; return n;
end $function$;
