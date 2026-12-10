-- Trackify: views extras, dados iniciais e endurecimento de acesso
-- Rode POR ÚLTIMO (depois de todas as migrações 20261016 a 20261019).
-- Pode rodar mais de uma vez sem problema.
--
-- As views base dos relatórios (vw_rel_atividades e vw_rel_dias) já vêm de 20261017_relatorios_gestao.sql.
-- Todas as views usam security_invoker: valem as regras de RLS de quem consulta
-- (ADM vê tudo, gerente só a própria equipe, colaborador só os próprios dados).

-- Equipe: quem é quem, com o gerente responsável
create or replace view public.vw_equipe
with (security_invoker = true) as
select
  u.id,
  u.nome_completo                          as pessoa,
  u.email,
  u.role                                   as funcao,
  u.ativo,
  u.permite_fim_semana,
  round(u.jornada_diaria_minutos / 60.0, 2) as jornada_horas,
  u.gestor_id,
  coalesce(g.nome_completo, 'Sem gerente') as gerente,
  u.criado_em
from public.perfis u
left join public.perfis g on g.id = u.gestor_id;

-- Resumo de cada dia de ponto, com contagem de atividades
create or replace view public.vw_ponto_resumo
with (security_invoker = true) as
select
  p.id,
  p.data,
  p.usuario_id,
  u.nome_completo                          as colaborador,
  u.gestor_id,
  coalesce(g.nome_completo, 'Sem gerente') as gerente,
  p.modalidade,
  p.entrada_1, p.saida_1, p.entrada_2, p.saida_2, p.entrada_3, p.saida_3,
  p.total_diario_horas,
  p.total_atividades_horas,
  p.total_aprovado_horas,
  p.registro_travado,
  count(a.id)                                                               as atividades,
  count(a.id) filter (where a.status_aprovacao is not distinct from 'Pendente') as pendentes
from public.apontamentos_ponto p
join public.perfis u      on u.id = p.usuario_id
left join public.perfis g on g.id = u.gestor_id
left join public.apontamentos_atividades a on a.ponto_id = p.id
group by p.id, u.nome_completo, u.gestor_id, g.nome_completo;

-- Fila de aprovação: atividades pendentes, da mais antiga para a mais nova
create or replace view public.vw_pendencias_aprovacao
with (security_invoker = true) as
select
  a.id,
  a.data,
  ((now() at time zone 'America/Sao_Paulo')::date - a.data)  as dias_pendente,
  a.usuario_id,
  u.nome_completo                                            as colaborador,
  u.gestor_id,
  coalesce(g.nome_completo, 'Sem gerente')                   as gerente,
  coalesce(pr.nome_projeto, 'Sem projeto')                   as projeto,
  coalesce(t.nome, 'Sem tipo')                               as tipo_atividade,
  a.descricao_atividade,
  a.duracao_realizada_minutos,
  round(a.duracao_realizada_minutos / 60.0, 2)               as horas_realizadas
from public.apontamentos_atividades a
join public.perfis u      on u.id = a.usuario_id
left join public.perfis g on g.id = u.gestor_id
left join public.projetos pr on pr.id = a.projeto_id
left join public.tipos_atividade t on t.id = a.tipo_atividade_id
where a.status_aprovacao is not distinct from 'Pendente'
order by a.data, u.nome_completo;

-- Tipos de atividade iniciais (edite, desative ou acrescente pelo SQL Editor quando quiser)
insert into public.tipos_atividade (nome) values
  ('Projeto'), ('Reunião'), ('Suporte'), ('Treinamento'), ('Sustentação'), ('Visita técnica')
on conflict (nome) do nothing;

-- Endurecimento: visitantes sem login não acessam nenhuma tabela nem view.
-- (A única função aberta ao anon é email_do_admin, usada na tela de login do ADM.)
revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
