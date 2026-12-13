-- HARPA – alkuarvot: koulutusryhmät 1–4 ja ylläpitäjä vastuutahona. Aja kerran.
begin;
insert into public.groups (name, kind, rotation_order, color, sort) values
  ('Ryhmä 1', 'ryhma', 1, '#b3261e', 1),
  ('Ryhmä 2', 'ryhma', 2, '#1f5fa8', 2),
  ('Ryhmä 3', 'ryhma', 3, '#2e7d32', 3),
  ('Ryhmä 4', 'ryhma', 4, '#c76a00', 4),
  ('haverto', 'muu',   null, '#6a3fa0', 10)
on conflict (name) do nothing;
commit;
-- Ensimmäinen pääkäyttäjä luodaan erikseen SQL Editorissa (ei repossa), esim.:
-- insert into public.members (name, username, pw_hash, role)
-- values ('Nimi', 'tunnus', extensions.crypt('alkusalasana', extensions.gen_salt('bf', 10)), 'paa');
