CREATE OR REPLACE FUNCTION public.swing_list_eligible(p_code text, p_name text, p_exchange text, p_venue text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select coalesce(p_name, '') !~* '(\mADR\M|\mADS\M|American Depositary|New York Registry|Depositary)'
     and coalesce(p_name, '') !~* '\m(warrants?|wts?|units?|rights?|preferred|pfd)\M'
     and coalesce(p_code, '') !~ '-(W|WS|U|R|P[A-Z]*)(-[A-Z]+)?$'
     and coalesce(p_code, '') !~ '\.(W|WS|U)$'
     and (p_exchange <> 'US' or p_venue in ('NYSE','NASDAQ','AMEX','NYSE MKT','BATS','NYSE ARCA'))
$function$;
