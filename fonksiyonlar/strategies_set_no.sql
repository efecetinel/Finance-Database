CREATE OR REPLACE FUNCTION public.strategies_set_no()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  -- Analiz ve strateji ayrı sırada numaralanır (Efe, 2026-11-12); sonucu yazılınca numara alır, bekleyenler numarasız.
  -- Kaldırılanlar (hidden) numara almaz (2026-11-19).
  if new.no is null and coalesce(new.kind,'test')<>'test' and new.result_short is not null and not coalesce(new.hidden,false) then
    select coalesce(max(no),0)+1 into new.no from strategies where kind=new.kind and id<>new.id and not coalesce(hidden,false);
  end if;
  return new;
end $function$;
