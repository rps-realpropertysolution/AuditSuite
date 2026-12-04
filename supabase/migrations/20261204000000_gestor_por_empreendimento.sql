-- ============================================================================
-- Gestor restrito aos empreendimentos vinculados
--
-- Regra:
--   • diretoria / administrador → veem todos os empreendimentos;
--   • gestor SEM vínculo        → vê todos (nada muda para quem já usa);
--   • gestor COM vínculo        → vê e edita só os vinculados;
--   • síndico / proprietário    → só os vinculados (e só relatórios publicados).
--
-- Um gestor restrito não pode se desvincular (zerar os vínculos o liberaria
-- para todos) nem se vincular a outros prédios; quem vê todos gerencia isso.
-- ============================================================================

create or replace function public.ve_todos_empreendimentos(_user_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$
  select exists (
      select 1 from public.user_roles
      where user_id = _user_id and role::text in ('diretoria', 'administrador')
    )
    or (
      exists (select 1 from public.user_roles where user_id = _user_id and role::text = 'gestor')
      and not exists (select 1 from public.empreendimento_acessos where user_id = _user_id)
    )
$$;

revoke execute on function public.ve_todos_empreendimentos(uuid) from anon, public;
grant execute on function public.ve_todos_empreendimentos(uuid) to authenticated;

create or replace function public.pode_ver_empreendimento(_emp uuid)
returns boolean language sql stable security definer set search_path = public
as $$
  select public.ve_todos_empreendimentos(auth.uid())
      or exists (
        select 1 from public.empreendimento_acessos
        where empreendimento_id = _emp and user_id = auth.uid()
      )
$$;

-- Cadastro do empreendimento: o time interno edita os que enxerga; criar um
-- novo exige ver todos (um gestor restrito não tem vínculo com o novo id).
drop policy if exists "emp: escrita interna" on public.empreendimentos;
create policy "emp: escrita interna" on public.empreendimentos
  for all to authenticated
  using (public.is_interno(auth.uid()) and public.pode_ver_empreendimento(id))
  with check (public.is_interno(auth.uid()) and public.pode_ver_empreendimento(id));

-- Vínculos: quem vê todos gerencia tudo; o gestor restrito só vincula
-- clientes externos (síndico/proprietário) aos prédios dele — nunca a si
-- mesmo nem a outro gestor (tirar o último vínculo liberaria tudo).
drop policy if exists "acessos: escrita interna" on public.empreendimento_acessos;
create policy "acessos: escrita interna" on public.empreendimento_acessos
  for all to authenticated
  using (
    public.ve_todos_empreendimentos(auth.uid())
    or (public.is_interno(auth.uid()) and not public.is_interno(user_id) and public.pode_ver_empreendimento(empreendimento_id))
  )
  with check (
    public.ve_todos_empreendimentos(auth.uid())
    or (public.is_interno(auth.uid()) and not public.is_interno(user_id) and public.pode_ver_empreendimento(empreendimento_id))
  );

-- Foto de capa do empreendimento: mesma regra de visibilidade.
create or replace function public.pode_gravar_foto(_nome text)
returns boolean language sql stable security definer set search_path = public
as $$
  select public.is_interno(auth.uid()) and case
    when (storage.foldername(_nome))[1] = 'empreendimento' then exists (
      select 1 from public.empreendimentos e
      where e.id::text = (storage.foldername(_nome))[2]
        and public.pode_ver_empreendimento(e.id)
    )
    else exists (
      select 1 from public.relatorios r
      where r.id::text = (storage.foldername(_nome))[1]
        and public.pode_ver_empreendimento(r.empreendimento_id)
    )
  end
$$;
