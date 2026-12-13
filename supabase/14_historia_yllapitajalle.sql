-- HARPA 14: Historia (pidetyt harjoitukset ja muutosloki) näkyy vain ylläpitäjälle. Muutosloki palautetaan vain pääkäyttäjälle.

create or replace function public.app_state(p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.members;
begin
  m := public._me(p_token);
  update public.members set last_seen = now() where id = m.id and (last_seen is null or last_seen < now() - interval '1 hour');
  return json_build_object(
    'today', public._today(),
    'me', json_build_object('id', m.id, 'name', m.name, 'username', m.username, 'role', m.role,
                            'group_id', m.group_id, 'must_change_pw', m.must_change_pw),
    'settings', (select json_build_object('default_start', to_char(default_start,'HH24:MI'), 'default_end', to_char(default_end,'HH24:MI'))
                 from public.settings where id = 1),
    'groups', coalesce((select json_agg(json_build_object('id', id, 'name', name, 'kind', kind, 'rotation_order', rotation_order,
                 'color', color, 'sort', sort) order by sort, id) from public.groups), '[]'),
    'seasons', coalesce((select json_agg(json_build_object('id', id, 'name', name, 'start_date', start_date, 'end_date', end_date,
                 'breaks', breaks, 'rotation', rotation) order by start_date) from public.seasons), '[]'),
    'practices', coalesce((select json_agg(json_build_object('id', p.id, 'season_id', p.season_id, 'date', p.date,
                 'start', to_char(public._p_start(p),'HH24:MI'), 'end', to_char(public._p_end(p),'HH24:MI'),
                 'own_start', to_char(p.start_time,'HH24:MI'), 'own_end', to_char(p.end_time,'HH24:MI'), 'group_id', p.group_id,
                 'card_id', p.card_id, 'cancelled', p.cancelled, 'extra', p.extra, 'group_manual', p.group_manual, 'note', p.note)
                 order by p.date, public._p_start(p)) from public.practices p), '[]'),
    'cards', coalesce((select json_agg(json_build_object('id', c.id, 'title', c.title, 'description', c.description,
                 'goals', c.goals, 'equipment', c.equipment, 'duration_min', c.duration_min, 'start_time', to_char(c.start_time,'HH24:MI'),
                 'links', c.links, 'location', c.location, 'basket', c.basket_group_id, 'created_by', c.created_by, 'created_by_name', cm.name,
                 'updated_at', c.updated_at, 'copied_from', c.copied_from) order by c.title)
                 from public.cards c left join public.members cm on cm.id = c.created_by), '[]'),
    'log', case when m.role = 'paa' then coalesce((select json_agg(x) from (select json_build_object('at', l.at, 'who', coalesce(lm.name,'–'),
                 'action', l.action, 'details', l.details) x
                 from public.audit_log l left join public.members lm on lm.id = l.member_id
                 order by l.at desc limit 300) q), '[]') else '[]'::json end,
    'members', case when m.role = 'paa' then coalesce((select json_agg(json_build_object('id', id, 'name', name,
                 'username', username, 'role', role, 'group_id', group_id, 'last_seen', last_seen,
                 'must_change_pw', must_change_pw, 'locked', locked_until is not null and locked_until > now())
                 order by name) from public.members), '[]') else null end
  );
end $$;
