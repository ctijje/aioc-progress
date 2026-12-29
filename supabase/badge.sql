-- Badge kelulusan. Aditif: tidak mengubah tabel atau fungsi yang sudah ada.
-- Syarat lulus: lunas, bukan akun tes/drop out/duplikat, Kartu Workflow ada, assessment akhir ('post') ada.
create table if not exists public.aioc_badge (
  kode text primary key default upper(substr(replace(gen_random_uuid()::text,'-',''),1,12)),
  registration_id uuid not null references public.challenge_registrations(id) on delete cascade,
  level text not null default 'AIO' check (level in ('AIO','AAO','AOR')), -- baru AIO yang diterbitkan
  batch text not null,
  urut int not null,
  nomor text not null unique, -- nomor sertifikat, mis. AIO-B2-0001. Tidak dipakai untuk membuka halaman.
  terbit date not null default (now() at time zone 'Asia/Jakarta')::date,
  aktif boolean not null default true,
  unique (registration_id, level),
  unique (level, batch, urut)
);
alter table public.aioc_badge enable row level security;
revoke all on public.aioc_badge from anon, authenticated;

-- Dipanggil dari halaman progres (kunci pribadi). Menerbitkan badge sekali, begitu syaratnya terpenuhi.
create or replace function public.aioc_badge_saya(p_kunci text) returns jsonb
language plpgsql volatile security definer set search_path to 'public' as $$
declare v_id uuid; v_batch text; v_urut int; v_out jsonb;
begin
  select r.id, r.batch into v_id, v_batch from challenge_registrations r
  where r.id = aioc_reg_dari_kunci(p_kunci)
    and coalesce(r.catatan_admin,'') !~* 'akun tes'
    and coalesce(r.status_peserta,'aktif') not in ('drop out','duplikat')
    and jsonb_typeof(r.workflow_kartu->'langkah') = 'array'
    and exists (select 1 from aioc_assessment a where a.registration_id = r.id and a.mode = 'post');
  if v_id is null then return null; end if;
  if not exists (select 1 from aioc_badge where registration_id = v_id and level = 'AIO') then
    perform pg_advisory_xact_lock(hashtext('aioc_badge'));
    select coalesce(max(urut),0) + 1 into v_urut from aioc_badge where level = 'AIO' and batch = v_batch;
    insert into aioc_badge(registration_id, level, batch, urut, nomor)
    values (v_id, 'AIO', v_batch, v_urut, 'AIO-B' || regexp_replace(v_batch,'\D','','g') || '-' || lpad(v_urut::text,4,'0'))
    on conflict (registration_id, level) do nothing;
  end if;
  select jsonb_build_object('kode', b.kode) into v_out from aioc_badge b where b.registration_id = v_id and b.level = 'AIO' and b.aktif;
  return v_out;
end $$;

-- Dibuka dengan kode acak, bukan nomor sertifikat, supaya data peserta lain tidak bisa ditebak dari nomor urut.
-- Verifikasi publik: hanya data yang tampil di badge. Tidak ada slug progres, nomor, email, atau skor.
create or replace function public.aioc_badge_lihat(p_kode text) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('kode', b.kode, 'nomor', b.nomor, 'level', b.level, 'nama', trim(r.nama), 'batch', t.nama,
                            'terbit', b.terbit, 'workflow', r.workflow_kartu->>'judul')
  from aioc_badge b join challenge_registrations r on r.id = b.registration_id
  join aioc_batch t on t.batch = b.batch
  where b.kode = upper(trim(p_kode)) and b.aktif
$$;
revoke all on function public.aioc_badge_saya(text), public.aioc_badge_lihat(text) from public;
grant execute on function public.aioc_badge_saya(text), public.aioc_badge_lihat(text) to anon, authenticated;
