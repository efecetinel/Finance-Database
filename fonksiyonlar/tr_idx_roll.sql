CREATE OR REPLACE FUNCTION public.tr_idx_roll()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
declare cur text[]; q date; qn date; ix text; ins text[]; outs text[]; r record;
begin
 truncate tr_idx_mem; truncate tr_idx_anom;
 foreach ix in array array['100','30'] loop
  select array_agg(code) into cur from tr_idx_anchor where idx=ix;
  qn := '2099-01-01';
  for q in select distinct period_start from tr_idx_chg order by 1 desc loop
   for r in select * from tr_idx_intra where idx=ix and eff>=q and eff<qn order by eff desc loop
     if not r.in_code = any(cur) then insert into tr_idx_anom values (ix,q,'intra_in',r.in_code,'dönem içi giren listede yok'); end if;
     if r.out_code = any(cur) then insert into tr_idx_anom values (ix,q,'intra_out',r.out_code,'dönem içi çıkan listede var'); end if;
     cur := array_remove(cur, r.in_code) || array(select r.out_code where not r.out_code = any(cur));
   end loop;
   insert into tr_idx_mem select ix,q,unnest(cur);
   select coalesce(array_agg(coalesce(m.new,c.code)) filter (where action='in'),'{}'),
          coalesce(array_agg(coalesce(m.new,c.code)) filter (where action='out'),'{}')
     into ins,outs from tr_idx_chg c left join tr_code_map m on m.old=c.code where idx=ix and period_start=q;
   insert into tr_idx_anom select ix,q,'in',x,'in ama listede yok' from unnest(ins) x where not x = any(cur);
   insert into tr_idx_anom select ix,q,'out',x,'out ama listede var' from unnest(outs) x where x = any(cur);
   cur := array(select x from unnest(cur) x where not x = any(ins)) || array(select x from unnest(outs) x where not x = any(cur));
   qn := q;
  end loop;
 end loop;
end $function$;
