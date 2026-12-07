CREATE OR REPLACE FUNCTION public.t71_noise(t text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
AS $function$
 select t ~* '(investigat|class action|shareholder alert|investor alert|securities fraud|rosen law|pomerantz|robbins|levi & korsinsky|bragar|faruqi|kessler topaz|glancy|bernstein liebhard|schall law|gross law|deadline|lead plaintiff|stocks? to (buy|watch|sell)|top \d+|\d+ (top |best |great |cheap |growth |dividend )?stocks|best stocks|buy zone|stock market (today|news)|transcript|assets under management|preliminary aum|month-end aum|mid-day|midday|movers|stocks moving|market update|earnings preview|earnings call (on|scheduled)|to (participate|present) (at|in)|conference call to discuss|price target|options|unusual|short interest)'
$function$;
