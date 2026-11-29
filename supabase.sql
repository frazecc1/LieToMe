-- Incolla tutto in Supabase > SQL Editor > Run

create table rooms(
  code text primary key,
  host_id text not null,
  phase text not null default 'lobby',   -- lobby | turn | reveal | scores | final
  settings jsonb not null default '{"turn_sec":300,"max_min":0,"s":true,"b":true}',
  queue text[] default '{}', turn int default 0, turn_id int default 0, tie_ids text[], round_no int default 1,
  indiziato text, phrase text, phrase_id int, used int[] default '{}',
  deadline timestamptz, started_at timestamptz, lied boolean,
  created_at timestamptz default now()
);
create table players(
  room_code text references rooms on delete cascade, id text, name text not null, score int default 0,
  primary key(room_code, id)
);
create table votes(
  room_code text references rooms on delete cascade, turn_id int, voter text, vote text,
  primary key(room_code, turn_id, voter)
);
create table reports(
  id bigserial primary key, phrase_id int, phrase text, note text, by text, at timestamptz default now()
);

alter table rooms enable row level security;
alter table players enable row level security;
alter table votes enable row level security;
alter table reports enable row level security;
create policy "all" on rooms for all using (true) with check (true);
create policy "all" on players for all using (true) with check (true);
create policy "all" on votes for all using (true) with check (true);
create policy "ins" on reports for insert with check (true);  -- le segnalazioni le leggi dalla dashboard

alter publication supabase_realtime add table rooms, players, votes;

-- Punteggi: +2 chi indovina, -1 chi sbaglia o non vota (solo giocatori online o che hanno votato).
-- L'indiziato prende +1 per ogni giocatore che ha perso punti (non negli spareggi).
-- Se hai già creato le tabelle, esegui solo questa funzione per aggiornarla.
create or replace function reveal(p_code text, p_lied boolean, p_online text[]) returns void
language plpgsql security definer as $$
declare r rooms; ans text; wrong int;
begin
  update rooms set phase='reveal', lied=p_lied where code=p_code and phase='turn' returning * into r;
  if not found then return; end if;
  ans := case when p_lied then 'bugia' else 'verita' end;
  with v as (
    select p.id, (select vote from votes where room_code=p_code and turn_id=r.turn_id and voter=p.id) as vote
    from players p
    where p.room_code=p_code and p.id<>r.indiziato and (r.tie_ids is null or p.id = any(r.tie_ids))
  ), ok as (
    select v.id, v.vote from v where v.vote is not null or v.id = any(p_online)
  ), up as (
    update players p set score = p.score + case when ok.vote = ans then 2 else -1 end
    from ok where p.room_code=p_code and p.id=ok.id returning 1
  )
  select count(*) filter (where ok.vote is distinct from ans) into wrong from ok;
  if r.tie_ids is null and wrong > 0 then
    update players set score = score + wrong where room_code=p_code and id=r.indiziato;
  end if;
end $$;
