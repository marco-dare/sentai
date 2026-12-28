-- Sentài · le persone proposte nel modulo, con il motivo
-- Da eseguire una volta nel progetto Supabase, dopo iscrizione-diretta.sql e siti.sql, e prima di pubblicare la funzione «proponi». Si può rilanciare.
--
-- Come funziona
--   1. Chi si aggiunge finisce di scrivere di sé. La pagina manda che cosa fa e la descrizione alla funzione «proponi», che le confronta con le schede in
--      archivio e risponde con chi ha qualcosa in comune, e perché. Il criterio è lo stesso delle connessioni (supabase/functions/_shared/affinita.ts).
--   2. Qui resta solo l'elenco dei proposti con il motivo, per meno di un giorno. Quello che la persona ha scritto non si salva finché non pubblica.
--   3. Quando pubblica, chi ha tenuto diventa subito una connessione, con il motivo scritto qui: dalla pagina non se ne può mandare uno diverso.
--      Chi ha tolto resta in legami con forza 0: non si vede e non torna, nemmeno quando «siti» confronta la scheda dopo la pubblicazione.

create table if not exists public.proposte (
  id uuid primary key default gen_random_uuid(),
  quando timestamptz not null default now(),
  lista jsonb                                    -- [{"n":20,"perche":"Entrambi organizzano eventi","forza":3}]. Vuota: Claude non ha ancora risposto
);
create index if not exists proposte_quando on public.proposte (quando);
alter table public.proposte enable row level security;   -- nessuna regola: da fuori non si legge e non si scrive
revoke all on public.proposte from anon, authenticated;
comment on table public.proposte is 'Chi è stato proposto nel modulo e perché. Si cancella da sola dopo 23 ore. Niente di quello che la persona ha scritto';

-- ogni ora si cancella quello che ha più di 23 ore: così niente resta più di un giorno
select cron.schedule('sentai-proposte', '35 * * * *', $$delete from public.proposte where quando < now() - interval '23 hours'$$);

-- ── il tetto ─────────────────────────────────────────────────────────────────
-- Ogni proposta costa qualche centesimo. Oltre 120 in un'ora o 300 in un giorno, per tutti insieme, la funzione si ferma e la pagina propone con le parole in comune.
create or replace function public.proposta_prendi()
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  nuova uuid;
begin
  perform pg_advisory_xact_lock(hashtext('sentai.proposta_prendi'));   -- una alla volta: senza, una raffica scavalca il tetto
  if (select count(*) from public.proposte p where p.quando > now() - interval '1 hour') >= 120
     or (select count(*) from public.proposte) >= 300 then
    return null;
  end if;
  insert into public.proposte default values returning id into nuova;
  return nuova;
end;
$$;

create or replace function public.proposta_salva(id uuid, lista jsonb)
returns void language sql security definer set search_path = ''
as $$ update public.proposte p set lista = $2 where p.id = $1 $$;

-- le chiama solo la funzione «proponi», con la chiave riservata
revoke all on function public.proposta_prendi() from public, anon, authenticated;
revoke all on function public.proposta_salva(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.proposta_prendi() to service_role;
grant execute on function public.proposta_salva(uuid, jsonb) to service_role;

-- ── aggiungere una scheda, con le sue connessioni ────────────────────────────
-- La funzione che chiama la pagina di oggi: come aggiungi_scheda_completa (iscrizione-diretta.sql), con gli stessi controlli e gli stessi freni, più le connessioni.
--   proposta   il codice ricevuto da «proponi». Con questo, vicini sono i numeri tenuti tra quelli proposti: diventano connessioni con il loro motivo
--              e nella scheda vicini e visti restano vuoti. Senza, vicini e visti valgono come prima: è quando la pagina propone con le parole in comune
--   tolti      i numeri di chi la persona ha tolto, in qualunque momento: non saranno collegati
-- È tutto un passo solo: se una parte non va, non si salva niente. Le funzioni di prima restano per chi ha il sito già aperto.
create or replace function public.aggiungi_scheda_affinita(
  scheda uuid,
  nome text,
  citta text default '',
  descrizione text default '',
  link text default '',
  email text default '',
  email_visibile boolean default false,
  inviti boolean default false,
  informativa text default '',
  vicini bigint[] default null,
  visti bigint default null,
  edizioni integer[] default null,
  ruolo text default '',
  telefono text default '',
  telefono_visibile boolean default false,
  proposta uuid default null,
  tolti bigint[] default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  tenuti alias for $10;
  via alias for $17;
  vis boolean;
  io bigint;
begin
  vis := public.aggiungi_scheda_completa($1, $2, $3, $4, $5, $6, $7, $8, $9,
    case when $16 is null then $10 end, case when $16 is null then $11 end, $12, $13, $14, $15);
  -- la stessa scheda mandata di nuovo entro un'ora passa da qui un'altra volta: vale l'ultima scelta. Dopo un'ora non cambia più niente, come là
  select p.n into io from public.persone p
   where p.id = md5($1::text)::uuid and p.utente is null and p.creata >= now() - interval '1 hour';
  if io is null then return vis; end if;

  insert into public.legami (a, b, perche, forza)
  select distinct on (x.n) least(io, x.n), greatest(io, x.n), left(x.perche, 160), least(greatest(x.forza, 1), 3)
    from public.proposte t
    cross join lateral jsonb_to_recordset(t.lista) as x (n bigint, perche text, forza integer)
    join public.persone p on p.n = x.n and p.approvata
   where t.id = $16 and x.n <> io and x.n = any(tenuti) and not x.n = any(coalesce(via, '{}')) and char_length(x.perche) >= 3
  on conflict (a, b) do update set perche = excluded.perche, forza = excluded.forza;

  insert into public.legami (a, b, perche, forza)
  select least(io, p.n), greatest(io, p.n), 'Tolto nel modulo', 0
    from public.persone p
   where p.n = any(via) and p.n <> io and p.approvata
   order by p.n limit 60
  on conflict (a, b) do update set perche = excluded.perche, forza = 0;
  return vis;
end;
$$;
revoke all on function public.aggiungi_scheda_affinita(uuid, text, text, text, text, text, boolean, boolean, text, bigint[], bigint, integer[], text, text, boolean, uuid, bigint[]) from public;
grant execute on function public.aggiungi_scheda_affinita(uuid, text, text, text, text, text, boolean, boolean, text, bigint[], bigint, integer[], text, text, boolean, uuid, bigint[]) to anon, authenticated;

-- Quante proposte nelle ultime 23 ore, ora per ora:
--   select date_trunc('hour', quando) as ora, count(*), round(avg(jsonb_array_length(lista)), 1) as in_media from public.proposte group by 1 order by 1;
-- Chi ha tolto chi nel modulo (NUMERO è la colonna n). Per rimettere una coppia si cancella la riga: al prossimo cambio di una delle due schede può tornare.
--   select a, b from public.legami where forza = 0 and perche = 'Tolto nel modulo' and NUMERO in (a, b);
