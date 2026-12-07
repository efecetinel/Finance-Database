CREATE OR REPLACE FUNCTION public.sh_sp_members(d date)
 RETURNS TABLE(permaticker bigint)
 LANGUAGE sql
 STABLE
AS $function$
  with snap as (select max(date) sd from sh_sp500 where action='historical' and date<=d),
  base as (select s.ticker from sh_sp500 s, snap where s.action='historical' and s.date=snap.sd),
  chg as (select s.ticker, s.action, s.date from sh_sp500 s, snap where s.action in ('added','removed') and s.date > snap.sd and s.date <= d),
  fin as (select ticker from base where ticker not in (select ticker from chg where action='removed' and not exists (select 1 from chg c2 where c2.ticker=chg.ticker and c2.action='added' and c2.date>chg.date))
          union select ticker from chg c where action='added' and not exists (select 1 from chg c2 where c2.ticker=c.ticker and c2.action='removed' and c2.date>c.date))
  select distinct t.permaticker from fin join sh_tickers2 t on t.ticker=fin.ticker $function$;
