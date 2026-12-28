-- Sentài · le domande a Claude: il tetto, l'anno di ingresso, le schede che Claude può leggere
-- Da eseguire una volta nel progetto Supabase, prima di accendere la funzione «chiedi» (supabase/functions/chiedi).
-- Si può rilanciare.
--
-- Ogni domanda costa qualcosa sul conto della Console di Claude. Qui si contano le domande, ora per ora, e oltre il tetto
-- la funzione risponde «troppe»: sul sito al posto di Claude risponde la ricerca. Non si salva chi ha chiesto, né che cosa.
-- I tetti: 150 domande in un'ora, 500 in un giorno, per tutti insieme: bastano per una sera con una sessantina di persone.
-- Si cambiano nella funzione qui sotto.
-- Il limite vero alla spesa resta quello messo nella Console.

create table if not exists public.domande_conto (
  ora timestamptz primary key,
  conto integer not null default 0
);
alter table public.domande_conto enable row level security;   -- nessuna regola: da fuori non si legge e non si scrive
revoke all on public.domande_conto from anon, authenticated;
comment on table public.domande_conto is 'Quante domande a Claude in ogni ora. Nessun testo e nessun dato di chi chiede';

create or replace function public.conta_domanda()
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  adesso timestamptz := date_trunc('hour', now());
begin
  perform pg_advisory_xact_lock(hashtext('sentai.conta_domanda'));   -- una alla volta: senza, una raffica scavalca il tetto
  delete from public.domande_conto d where d.ora < now() - interval '2 days';
  if coalesce((select d.conto from public.domande_conto d where d.ora = adesso), 0) >= 150
     or coalesce((select sum(d.conto) from public.domande_conto d where d.ora > now() - interval '24 hours'), 0) >= 500 then
    return false;
  end if;
  insert into public.domande_conto as d (ora, conto) values (adesso, 1)
    on conflict (ora) do update set conto = d.conto + 1;
  return true;
end;
$$;

-- la chiama solo la funzione «chiedi», con la chiave riservata: dalla pagina non si può, altrimenti chiunque esaurirebbe il tetto
revoke all on function public.conta_domanda() from public, anon, authenticated;
grant execute on function public.conta_domanda() to service_role;


-- ── L'anno di ingresso ──────────────────────────────────────────────────────────────────────────────────────────
-- L'informativa dice che della data di ingresso è pubblico solo l'anno. Da fuori si legge questa colonna, non «creata».
alter table public.persone
  add column if not exists anno integer
  generated always as (extract(year from (creata at time zone 'Europe/Rome'))::integer) stored;
comment on column public.persone.anno is 'Anno di ingresso: della data è il solo pezzo che si legge da fuori';
grant select (anno) on public.persone to anon, authenticated;

-- DA LANCIARE A MANO, una volta, solo quando la pagina che legge «anno» è online (prima, il sito di prima smette di caricare le schede).
-- Nel progetto vero è già stata lanciata il 27 dicembre 2026:
--   revoke select (creata) on public.persone from anon, authenticated;


-- ── Le schede che Claude può leggere ────────────────────────────────────────────────────────────────────────────
-- Solo quelle pubblicate, e solo di chi ha accettato un'informativa che parla di Claude: la prima è la versione scritta
-- qui sotto. Chi si è aggiunto con una versione precedente resta fuori finché non dà un nuovo consenso, da qualunque
-- strada arrivi la domanda. Se un giorno la soglia cambia, si cambia la data qui e si rilancia.
-- Per vedere chi resta fuori (dal SQL Editor):
--   select n, nome, informativa from public.persone where approvata and informativa collate "C" < '2026-12-28' order by n;
-- «posto» è il numero che la pagina mostra accanto alla persona (il posto tra tutte le schede pubblicate, in ordine di arrivo):
-- a Claude va quello, così «chi è il numero 3» vuol dire la stessa persona sul sito e nella risposta.
-- «pubblicate» è quante schede mostra la pagina: se sono più di quelle che tornano qui, Claude sa che ne legge solo una parte.
-- il ruolo (iscrizione-diretta.sql) entra davanti alla descrizione, solo se l'ha scritto o confermato la persona
drop function if exists public.schede_per_domande();   -- serve per cambiare le colonne: «create or replace» da solo non basta
create function public.schede_per_domande()
returns table (n bigint, posto bigint, pubblicate bigint, nome text, citta text, descrizione text, link text, anno integer)
language sql
stable
security definer
set search_path = ''
as $$
  select t.n, t.posto, t.pubblicate, t.nome, t.citta, t.descrizione, t.link, t.anno
    from (select p.n, p.nome, p.citta, concat_ws('. ', case when not p.ruolo_proposto then nullif(p.ruolo, '') end, nullif(p.descrizione, '')) as descrizione, p.link, p.anno, p.informativa,
                 row_number() over (order by p.n) as posto,
                 count(*) over () as pubblicate
            from public.persone p
           where p.approvata) t
   where t.informativa ~ '^\d{4}-\d{2}-\d{2}$'              -- solo una data scritta per intero: un valore storto non passa per caso
     and t.informativa collate "C" >= '2026-12-28'
   order by t.n
   limit 2000
$$;
comment on function public.schede_per_domande() is 'Le schede che la funzione «chiedi» può passare a Claude: pubblicate, e di chi ha accettato l''informativa che lo dice';

-- la chiama solo la funzione «chiedi», con la chiave riservata
revoke all on function public.schede_per_domande() from public, anon, authenticated;
grant execute on function public.schede_per_domande() to service_role;
