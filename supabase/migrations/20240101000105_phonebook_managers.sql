-- Migration 105: ผู้ดูแลสมุดโทรศัพท์ผู้บริหาร (ติ๊กสิทธิ์รายคน) + ประวัติการแก้ไข
-- ศน. ที่ได้รับสิทธิ์ เพิ่ม/แก้/ย้ายโรงเรียน/ลบ ผู้บริหารได้เอง (ผู้บริหารเปลี่ยนเบอร์/ย้ายบ่อย)
-- แต่แตะการตั้งค่าความเป็นส่วนตัว (visibility/อีเมล/ไลน์/รูป) ไม่ได้ — เป็นของแอดมิน/โรงเรียนเจ้าของ
-- รันซ้ำได้

-- ─── 1) สิทธิ์รายคน (กันติ๊กให้ตัวเองด้วย trigger guard_profile_privileges ของ 0103 อยู่แล้ว เพราะขึ้นต้น can_) ──
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS can_manage_phonebook boolean NOT NULL DEFAULT false;

CREATE OR REPLACE FUNCTION public.is_phonebook_manager()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = auth.uid()
      AND (role IN ('super_admin', 'admin') OR (can_manage_phonebook AND is_active))
  );
$$;
REVOKE ALL ON FUNCTION public.is_phonebook_manager() FROM public, anon;
GRANT EXECUTE ON FUNCTION public.is_phonebook_manager() TO authenticated;

-- ─── 2) RLS ของ school_principals ────────────────────────────────────────────
DROP POLICY IF EXISTS "principals: read staff or own school" ON public.school_principals;
CREATE POLICY "principals: read staff or own school"
  ON public.school_principals FOR SELECT TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.profiles
            WHERE id = auth.uid()
              AND role IN ('super_admin','admin','supervisor','staff'))
    OR EXISTS (SELECT 1 FROM public.profiles p
               WHERE p.id = auth.uid() AND p.school_id = school_principals.school_id)
    OR public.is_phonebook_manager()
  );

-- WITH CHECK แยกจาก USING: ผู้ดูแลสมุดโทรศัพท์ย้ายผู้บริหารไปโรงเรียนอื่นได้
-- บัญชีโรงเรียนยังย้ายแถวออกไปโรงอื่นไม่ได้ (แถวใหม่ต้องเป็นโรงตัวเอง)
DROP POLICY IF EXISTS "principals: write" ON public.school_principals;
CREATE POLICY "principals: write"
  ON public.school_principals FOR ALL TO authenticated
  USING (
    public.is_phonebook_manager()
    OR EXISTS (SELECT 1 FROM public.profiles p
               WHERE p.id = auth.uid() AND p.school_id = school_principals.school_id)
  )
  WITH CHECK (
    public.is_phonebook_manager()
    OR EXISTS (SELECT 1 FROM public.profiles p
               WHERE p.id = auth.uid() AND p.school_id = school_principals.school_id)
  );

-- ─── 3) กันแตะการตั้งค่าความเป็นส่วนตัว + ทำความสะอาดเบอร์ ─────────────────────
CREATE OR REPLACE FUNCTION public.guard_principal_privacy()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_privileged boolean;
BEGIN
  -- เบอร์: เหลือแต่ตัวเลข ว่าง = NULL ต้องขึ้นต้น 0 และมี 9-10 หลัก
  NEW.phone := NULLIF(regexp_replace(COALESCE(NEW.phone, ''), '\D', '', 'g'), '');
  IF NEW.phone IS NOT NULL AND NEW.phone !~ '^0\d{8,9}$' THEN
    RAISE EXCEPTION 'เบอร์โทรไม่ถูกต้อง (ต้องขึ้นต้น 0 และมี 9-10 หลัก)' USING ERRCODE = '22023';
  END IF;
  NEW.name := btrim(regexp_replace(NEW.name, '\s+', ' ', 'g'));
  IF NEW.name = '' THEN RAISE EXCEPTION 'กรุณากรอกชื่อผู้บริหาร' USING ERRCODE = '22023'; END IF;
  NEW.updated_at := now();

  -- ระบบ/service role · แอดมิน · บัญชีโรงเรียนเจ้าของแถว → ไม่จำกัด
  IF auth.uid() IS NULL THEN RETURN NEW; END IF;
  SELECT (p.role IN ('super_admin','admin'))
      OR (p.school_id IS NOT NULL AND p.school_id = NEW.school_id
          AND (TG_OP = 'INSERT' OR p.school_id = OLD.school_id))
    INTO v_privileged
    FROM public.profiles p WHERE p.id = auth.uid();
  IF COALESCE(v_privileged, false) THEN RETURN NEW; END IF;

  -- ผู้ดูแลสมุดโทรศัพท์: แก้ได้แค่ชื่อ/ตำแหน่ง/เบอร์/โรงเรียน/ลำดับ
  IF TG_OP = 'INSERT' THEN
    NEW.visibility := '{"phone":false,"email":false,"line":false}'::jsonb;
    NEW.email := NULL; NEW.line_id := NULL; NEW.photo_url := NULL;
    NEW.created_by := auth.uid();
  ELSE
    NEW.visibility := OLD.visibility;
    NEW.email      := OLD.email;
    NEW.line_id    := OLD.line_id;
    NEW.photo_url  := OLD.photo_url;
    NEW.created_by := OLD.created_by;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_principal_privacy ON public.school_principals;
CREATE TRIGGER guard_principal_privacy
  BEFORE INSERT OR UPDATE ON public.school_principals
  FOR EACH ROW EXECUTE FUNCTION public.guard_principal_privacy();

-- ─── 4) ประวัติการแก้ไข ─────────────────────────────────────────────────────
-- principal_id/school_id ไม่ใส่ FK: ประวัติต้องอยู่ต่อหลังลบผู้บริหาร/โรงเรียน
CREATE TABLE IF NOT EXISTS public.school_principal_logs (
  id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  principal_id uuid NOT NULL,
  school_id    uuid,
  action       text NOT NULL CHECK (action IN ('insert','update','delete')),
  changed_by   uuid,
  old_data     jsonb,
  new_data     jsonb,
  created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_principal_logs_created_idx ON public.school_principal_logs (created_at DESC);
CREATE INDEX IF NOT EXISTS school_principal_logs_principal_idx ON public.school_principal_logs (principal_id);

ALTER TABLE public.school_principal_logs ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "principal logs: read managers" ON public.school_principal_logs;
CREATE POLICY "principal logs: read managers"
  ON public.school_principal_logs FOR SELECT TO authenticated
  USING (public.is_phonebook_manager());
REVOKE ALL ON public.school_principal_logs FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.school_principal_logs FROM authenticated;
GRANT SELECT ON public.school_principal_logs TO authenticated;

-- เก็บชื่อโรงเรียนไว้ในประวัติด้วย จะได้อ่านออกแม้โรงเรียนถูกลบ/เปลี่ยนชื่อภายหลัง
CREATE OR REPLACE FUNCTION public.log_principal_change()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_old jsonb;
  v_new jsonb;
BEGIN
  IF TG_OP IN ('UPDATE','DELETE') THEN
    v_old := jsonb_build_object('name', OLD.name, 'position', OLD.position, 'phone', OLD.phone,
               'school_id', OLD.school_id,
               'school_name', (SELECT name FROM public.schools WHERE id = OLD.school_id));
  END IF;
  IF TG_OP IN ('UPDATE','INSERT') THEN
    v_new := jsonb_build_object('name', NEW.name, 'position', NEW.position, 'phone', NEW.phone,
               'school_id', NEW.school_id,
               'school_name', (SELECT name FROM public.schools WHERE id = NEW.school_id));
  END IF;
  IF TG_OP = 'UPDATE' AND v_old = v_new THEN RETURN NULL; END IF;   -- ช่องที่สนใจไม่เปลี่ยน

  INSERT INTO public.school_principal_logs (principal_id, school_id, action, changed_by, old_data, new_data)
  VALUES (COALESCE(NEW.id, OLD.id), COALESCE(NEW.school_id, OLD.school_id), lower(TG_OP),
          auth.uid(), v_old, v_new);
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS log_principal_change ON public.school_principals;
CREATE TRIGGER log_principal_change
  AFTER INSERT OR UPDATE OR DELETE ON public.school_principals
  FOR EACH ROW EXECUTE FUNCTION public.log_principal_change();

-- ─── 5) RPC แก้เบอร์เดิม (0094) → ใช้สิทธิ์เดียวกัน ────────────────────────────
CREATE OR REPLACE FUNCTION public.set_principal_phone(p_id uuid, p_phone text)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v text;
BEGIN
  IF NOT public.is_phonebook_manager() THEN
    RAISE EXCEPTION 'ไม่มีสิทธิ์แก้ไขสมุดโทรศัพท์' USING ERRCODE = '42501';
  END IF;
  UPDATE school_principals SET phone = p_phone WHERE id = p_id RETURNING phone INTO v;
  IF NOT FOUND THEN RAISE EXCEPTION 'ไม่พบผู้บริหาร'; END IF;
  RETURN v;
END $$;
