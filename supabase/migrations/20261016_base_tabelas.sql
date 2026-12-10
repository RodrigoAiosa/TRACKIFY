-- Trackify: tabelas base, relacionamentos, índices e cadastro automático de perfil
-- Rode PRIMEIRO. As demais migrações (20261017 em diante) assumem que estas tabelas existem.
-- Pode rodar mais de uma vez sem problema.
--
-- Mapa de relacionamentos:
--   auth.users 1─1 perfis                       (perfis.id = auth.users.id)
--   perfis     1─N perfis                       (perfis.gestor_id -> gerente responsável)
--   perfis     1─N apontamentos_ponto           (um registro de ponto por pessoa e dia)
--   apontamentos_ponto 1─N apontamentos_atividades
--   perfis     1─N apontamentos_atividades      (dono e gestor_id)
--   projetos / tipos_atividade 1─N apontamentos_atividades

create extension if not exists pgcrypto with schema extensions;
create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

-- ============ PERFIS ============
create table if not exists public.perfis (
  id                 uuid primary key references auth.users (id) on delete cascade,
  nome_completo      text not null,
  username           text,
  email              text,
  role               text not null default 'colaborador'
                       check (role in ('colaborador', 'gestor', 'admin')),
  sexo               text,
  celular            text,
  gestor_id          uuid references public.perfis (id) on delete set null,
  permite_fim_semana boolean not null default false,
  criado_em          timestamptz not null default now(),
  atualizado_em      timestamptz not null default now(),
  constraint perfis_nao_e_o_proprio_gestor check (gestor_id is distinct from id)
);
create index if not exists idx_perfis_role on public.perfis (role);
create index if not exists idx_perfis_username_lower on public.perfis (lower(username));

-- ============ PROJETOS e TIPOS DE ATIVIDADE ============
create table if not exists public.projetos (
  id            bigint generated always as identity primary key,
  nome_projeto  text not null check (char_length(btrim(nome_projeto)) > 0),
  descricao     text,
  ativo         boolean not null default true,
  criado_em     timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);

create table if not exists public.tipos_atividade (
  id        bigint generated always as identity primary key,
  nome      text not null unique check (char_length(btrim(nome)) > 0),
  ativo     boolean not null default true,
  criado_em timestamptz not null default now()
);

-- ============ PONTO (um por pessoa e dia) ============
create table if not exists public.apontamentos_ponto (
  id                     uuid primary key default gen_random_uuid(),
  usuario_id             uuid not null references public.perfis (id) on delete cascade,
  data                   date not null,
  modalidade             text check (modalidade in ('Presencial', 'Remoto')),
  entrada_1              time,
  saida_1                time,
  entrada_2              time,
  saida_2                time,
  entrada_3              time,
  saida_3                time,
  total_diario_horas     numeric(6, 2) not null default 0 check (total_diario_horas >= 0),
  total_atividades_horas numeric(6, 2) not null default 0,
  total_aprovado_horas   numeric(6, 2) not null default 0,
  registro_travado       boolean not null default false,
  criado_em              timestamptz not null default now(),
  atualizado_em          timestamptz not null default now(),
  constraint ponto_um_por_pessoa_e_dia unique (usuario_id, data)
);
create index if not exists idx_ponto_data on public.apontamentos_ponto (data);

-- ============ ATIVIDADES (N por dia de ponto) ============
create table if not exists public.apontamentos_atividades (
  id                        uuid primary key default gen_random_uuid(),
  ponto_id                  uuid references public.apontamentos_ponto (id) on delete cascade,
  usuario_id                uuid not null references public.perfis (id) on delete cascade,
  gestor_id                 uuid references public.perfis (id) on delete set null,
  data                      date not null,
  projeto_id                bigint references public.projetos (id) on delete set null,
  tipo_atividade_id         bigint references public.tipos_atividade (id) on delete set null,
  descricao_atividade       text not null check (char_length(btrim(descricao_atividade)) > 0),
  prioridade_dia            smallint not null default 1 check (prioridade_dia between 1 and 3),
  data_prevista             date,
  duracao_prevista_minutos  integer not null default 0 check (duracao_prevista_minutos >= 0),
  duracao_realizada_minutos integer not null default 0 check (duracao_realizada_minutos >= 0),
  intercorrencias           text,
  duracao_autorizada_minutos integer not null default 0,
  duracao_aprovada_minutos  integer not null default 0 check (duracao_aprovada_minutos >= 0),
  status_aprovacao          text not null default 'Pendente'
                              check (status_aprovacao in ('Pendente', 'Aprovado Integral', 'Aprovado Parcial', 'Glosado/Rejeitado')),
  "motivo_nao_aprovação"    text,
  registro_travado          boolean not null default false,
  criado_em                 timestamptz not null default now(),
  atualizado_em             timestamptz not null default now()
);
create index if not exists idx_atividades_data on public.apontamentos_atividades (data);
create index if not exists idx_atividades_projeto on public.apontamentos_atividades (projeto_id);
create index if not exists idx_atividades_tipo on public.apontamentos_atividades (tipo_atividade_id);
create index if not exists idx_atividades_status on public.apontamentos_atividades (status_aprovacao);

-- ============ Carimbo de atualização ============
create or replace function private.set_atualizado_em()
returns trigger
language plpgsql
as $$
begin
  new.atualizado_em := now();
  return new;
end;
$$;
revoke all on function private.set_atualizado_em() from public, anon, authenticated;

drop trigger if exists trg_atualizado_em on public.perfis;
create trigger trg_atualizado_em before update on public.perfis
  for each row execute function private.set_atualizado_em();
drop trigger if exists trg_atualizado_em on public.projetos;
create trigger trg_atualizado_em before update on public.projetos
  for each row execute function private.set_atualizado_em();
drop trigger if exists trg_atualizado_em on public.apontamentos_ponto;
create trigger trg_atualizado_em before update on public.apontamentos_ponto
  for each row execute function private.set_atualizado_em();
drop trigger if exists trg_atualizado_em on public.apontamentos_atividades;
create trigger trg_atualizado_em before update on public.apontamentos_atividades
  for each row execute function private.set_atualizado_em();

-- ============ Cadastro automático do perfil ao criar o usuário ============
-- (a versão final desta função, com a regra do ADM inicial, vem em 20261018_admin_inicial_funchal.sql)
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.perfis (id, nome_completo, username, role, sexo, celular, email)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'nome_completo', new.email),
    coalesce(new.raw_user_meta_data->>'username', split_part(new.email, '@', 1)),
    'colaborador',
    new.raw_user_meta_data->>'sexo',
    new.raw_user_meta_data->>'celular',
    new.email
  );
  return new;
end;
$$;
revoke all on function public.handle_new_user() from public, anon, authenticated;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- ============ RLS: liga em todas as tabelas base (as políticas vêm nas migrações seguintes) ============
alter table public.perfis                  enable row level security;
alter table public.projetos                enable row level security;
alter table public.tipos_atividade         enable row level security;
alter table public.apontamentos_ponto      enable row level security;
alter table public.apontamentos_atividades enable row level security;

-- Leitura de projetos e tipos: qualquer usuário logado (escrita: ver 20261017_projetos_gestao.sql)
drop policy if exists projetos_select on public.projetos;
create policy projetos_select on public.projetos for select to authenticated using (true);
drop policy if exists tipos_select on public.tipos_atividade;
create policy tipos_select on public.tipos_atividade for select to authenticated using (true);
