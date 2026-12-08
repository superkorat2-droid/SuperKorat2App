-- ════════════════════════════════════════════════════════════════════════════
-- 0106 — ศน. ดูแลศูนย์เครือข่าย → แก้คำตอบ/ปลดล็อกแบบนิเทศของโรงเรียนในศูนย์ตัวเองได้
--        + หน้าสถานะแบบนิเทศสาธารณะส่ง อำเภอ/ศูนย์ ของแต่ละโรงเรียนมาด้วย (ไว้กรอง)
--
-- เพิ่มอย่างเดียว ไม่ลบ/ไม่แก้ข้อมูลเดิม:
--   • ตารางใหม่ supervisor_school_groups (แอดมินเท่านั้นที่เขียนได้)
--   • สิทธิ์ update คำตอบ = เดิม (แอดมิน/ผู้ดูแลทั้งหมด/ผู้สร้าง/ผู้รับผิดชอบแบบ)
--                          OR โรงเรียนของคำตอบอยู่ในศูนย์ที่ ศน. คนนั้นดูแล
--   • get_supervision_status_public: เพิ่มคีย์ district, school_group ในแต่ละโรงเรียน
--     (โครงเดิม id/name ยังอยู่ หน้าเก่าที่ยังเปิดค้างใช้ต่อได้)
--
-- ทำไมไม่ใส่เป็นคอลัมน์ใน profiles: trigger guard_profile_privileges (0103) บังคับคอลัมน์
-- can_* เป็น false ตอน INSERT — ถ้าเป็น text[] จะ cast พัง · ตารางแยกคุมสิทธิ์ด้วย RLS ตรง ๆ
-- ════════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS public.supervisor_school_groups (
  profile_id   uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  school_group text NOT NULL CHECK (school_group <> ''),
  created_at   timestamptz NOT NULL DEFAULT now(),
  created_by   uuid DEFAULT auth.uid(),
  PRIMARY KEY (profile_id, school_group)
);

ALTER TABLE public.supervisor_school_groups ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "ssg: authenticated read" ON public.supervisor_school_groups;
CREATE POLICY "ssg: authenticated read" ON public.supervisor_school_groups
  FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS "ssg: admin write" ON public.supervisor_school_groups;
CREATE POLICY "ssg: admin write" ON public.supervisor_school_groups
  FOR ALL TO authenticated
  USING (public.get_my_role() IN ('super_admin', 'admin'))
  WITH CHECK (public.get_my_role() IN ('super_admin', 'admin'));

REVOKE ALL ON public.supervisor_school_groups FROM anon;
GRANT SELECT, INSERT, DELETE ON public.supervisor_school_groups TO authenticated;

-- โรงเรียนนี้อยู่ในศูนย์ที่ "ฉัน" (ศน.) ดูแลไหม · ต้องยังเป็น ศน./แอดมินอยู่ (เปลี่ยน role แล้วสิทธิ์หลุดเอง)
CREATE OR REPLACE FUNCTION public.is_my_supervised_school(p_school_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT p_school_id IS NOT NULL
     AND public.get_my_role() IN ('supervisor', 'super_admin', 'admin')
     AND EXISTS (
       SELECT 1
       FROM public.schools s
       JOIN public.supervisor_school_groups g ON g.school_group = s.school_group
       WHERE s.id = p_school_id AND g.profile_id = auth.uid()
     );
$$;

REVOKE ALL ON FUNCTION public.is_my_supervised_school(uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.is_my_supervised_school(uuid) TO authenticated;

-- ── RLS: update คำตอบ ──────────────────────────────────────────────────────
DROP POLICY IF EXISTS "supervision_responses: manager update" ON public.supervision_responses;
CREATE POLICY "supervision_responses: manager update" ON public.supervision_responses
  FOR UPDATE
  USING      (public.can_manage_supervision_form(form_id) OR public.is_my_supervised_school(school_id))
  WITH CHECK (public.can_manage_supervision_form(form_id) OR public.is_my_supervised_school(school_id));

DROP POLICY IF EXISTS "supervision_answers: manager insert" ON public.supervision_answers;
CREATE POLICY "supervision_answers: manager insert" ON public.supervision_answers
  FOR INSERT
  WITH CHECK (EXISTS (
    SELECT 1 FROM public.supervision_responses r
    WHERE r.id = supervision_answers.response_id
      AND (public.can_manage_supervision_form(r.form_id) OR public.is_my_supervised_school(r.school_id))
  ));

DROP POLICY IF EXISTS "supervision_answers: manager update" ON public.supervision_answers;
CREATE POLICY "supervision_answers: manager update" ON public.supervision_answers
  FOR UPDATE
  USING (EXISTS (
    SELECT 1 FROM public.supervision_responses r
    WHERE r.id = supervision_answers.response_id
      AND (public.can_manage_supervision_form(r.form_id) OR public.is_my_supervised_school(r.school_id))
  ))
  WITH CHECK (EXISTS (
    SELECT 1 FROM public.supervision_responses r
    WHERE r.id = supervision_answers.response_id
      AND (public.can_manage_supervision_form(r.form_id) OR public.is_my_supervised_school(r.school_id))
  ));

-- ── สถานะสาธารณะ: เพิ่ม district / school_group ──────────────────────────────
-- ลอกจากนิยามปัจจุบัน (0088) เปลี่ยนแค่ jsonb_build_object ของแต่ละโรงเรียน
CREATE OR REPLACE FUNCTION public.get_supervision_status_public(p_form_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_visibility text;
  v_target     text;
  v_target_sch uuid[];
  v_responded  jsonb;
  v_pending    jsonb;
  v_total      int := 0;
BEGIN
  SELECT status_visibility, target, target_schools
  INTO v_visibility, v_target, v_target_sch
  FROM public.supervision_forms
  WHERE id = p_form_id AND status = 'published';

  IF v_visibility IS NULL OR v_visibility = 'hidden' THEN
    RETURN jsonb_build_object('error', 'not_accessible');
  END IF;

  SELECT jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name,
                                      'district', s.district, 'school_group', s.school_group) ORDER BY s.name)
  INTO v_responded
  FROM public.supervision_responses sr
  JOIN public.schools s ON s.id = sr.school_id
  WHERE sr.form_id = p_form_id AND sr.is_complete = true AND sr.school_id IS NOT NULL;

  WITH done AS (
    SELECT DISTINCT sr.school_id
    FROM public.supervision_responses sr
    WHERE sr.form_id = p_form_id AND sr.is_complete = true AND sr.school_id IS NOT NULL
  ),
  targets AS (
    SELECT s.id, s.name, s.district, s.school_group, (d.school_id IS NOT NULL) AS responded
    FROM public.schools s
    LEFT JOIN done d ON d.school_id = s.id
    WHERE (v_target = 'all' OR s.id = ANY(v_target_sch))
      AND (s.is_active OR d.school_id IS NOT NULL)
  )
  SELECT COUNT(*)::int,
         jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name,
                                      'district', t.district, 'school_group', t.school_group) ORDER BY t.name)
           FILTER (WHERE NOT t.responded)
  INTO v_total, v_pending
  FROM targets t;

  RETURN jsonb_build_object(
    'total',             v_total,
    'responded',         COALESCE(jsonb_array_length(v_responded), 0),
    'responded_schools', COALESCE(v_responded, '[]'::jsonb),
    'pending_schools',   COALESCE(v_pending,   '[]'::jsonb)
  );
END;
$function$;
