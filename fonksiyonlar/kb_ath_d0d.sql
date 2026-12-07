CREATE OR REPLACE FUNCTION public.kb_ath_d0d()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
-- aşama 4: kazanc_bulten.d0d = tepki günü (kabul NY 16:00 sonrası → sonraki işlem günü)
declare n int;
begin
  with a as (select b.accession, b.permaticker, k.kabul,
                    (select min(s.date) from sh_sep s where s.permaticker = b.permaticker
                      and s.date >= case when k.kabul::time >= time '16:00' then k.kabul::date + 1 else k.kabul::date end
                      and s.date <= k.kabul::date + 10) t
             from kazanc_bulten b join kazanc_bulten_istek q on q.accession = b.accession and q.asama = 4
             join kazanc_bulten_8k k on k.accession = b.accession)
  update kazanc_bulten b set d0d = a.t from a where a.accession = b.accession and a.t is not null and b.d0d is distinct from a.t;
  get diagnostics n = row_count;
  return n;
end $function$;
