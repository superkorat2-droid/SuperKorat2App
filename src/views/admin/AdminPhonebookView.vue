<script setup>
import { ref, computed, onMounted, onUnmounted } from 'vue'
import Swal from 'sweetalert2'
import { supabase } from '../../supabase'
import { telHref } from '../../composables/useMapLink'
import { fmtThaiDateTime } from '../../composables/useSupervisionWindow'

// สมุดโทรศัพท์ผู้บริหาร — ใช้เฉพาะ ศน./เจ้าหน้าที่/แอดมิน (RLS ของ school_principals คุมอีกชั้น)
const rows    = ref([])
const loading = ref(true)
const searchQ = ref('')
const filterDistrict = ref('all')
const filterGroup    = ref('all')
const filterPos      = ref('all')
const onlyPhone      = ref(false)
const copiedId = ref(null)

// แก้ไขได้: แอดมิน หรือคนที่ติ๊กสิทธิ์ "จัดการสมุดโทรศัพท์ผู้บริหาร" (profiles.can_manage_phonebook — migration 105)
// DB ตรวจซ้ำด้วย is_phonebook_manager() — คนอื่นดูและโทรได้อย่างเดียว
const canEdit = ref(false)

onMounted(async () => {
  const { data: { user } } = await supabase.auth.getUser()
  if (user) {
    const { data: me } = await supabase.from('profiles').select('role, can_manage_phonebook, is_active').eq('id', user.id).single()
    canEdit.value = ['super_admin', 'admin'].includes(me?.role) || (me?.can_manage_phonebook === true && me?.is_active !== false)
  }
  const { data } = await supabase
    .from('school_principals')
    .select('id, school_id, name, position, phone, visibility, schools!inner(name, district, school_group, is_active)')
    .eq('schools.is_active', true)
  rows.value = (data || []).map(p => ({ ...p, school: p.schools }))
  loading.value = false
})

const thSort = (a, b) => String(a).localeCompare(String(b), 'th', { numeric: true })
const districts = computed(() => [...new Set(rows.value.map(r => r.school.district))].sort(thSort))
const groups = computed(() => {
  const src = filterDistrict.value === 'all' ? rows.value : rows.value.filter(r => r.school.district === filterDistrict.value)
  return [...new Set(src.map(r => r.school.school_group))].sort(thSort)
})
const POSITIONS = ['ผู้อำนวยการ', 'รักษาการผู้อำนวยการ', 'รองผู้อำนวยการ', 'ผู้ช่วยผู้อำนวยการ', 'ครูรักษาการ']
// ตัวเลือกตำแหน่ง: มาตรฐานก่อน แล้วตามด้วยตำแหน่งอื่นที่มีในข้อมูลจริง
const positions = computed(() => {
  const present = new Set(rows.value.map(r => r.position))
  return [...POSITIONS.filter(p => present.has(p)), ...[...present].filter(p => !POSITIONS.includes(p)).sort(thSort)]
})

function onDistrictChange() { filterGroup.value = 'all' }

const digits = s => String(s || '').replace(/\D/g, '')
const filtered = computed(() => {
  const q = searchQ.value.trim().replace(/\s+/g, '')
  const qd = digits(q)
  return rows.value
    .filter(r => {
      if (filterDistrict.value !== 'all' && r.school.district !== filterDistrict.value) return false
      if (filterGroup.value !== 'all' && r.school.school_group !== filterGroup.value) return false
      if (filterPos.value !== 'all' && r.position !== filterPos.value) return false
      if (onlyPhone.value && !r.phone) return false
      if (!q) return true
      return (r.name + r.school.name).replace(/\s+/g, '').includes(q) || (qd && digits(r.phone).includes(qd))
    })
    .sort((a, b) =>
      thSort(a.school.district, b.school.district) ||
      thSort(a.school.school_group, b.school.school_group) ||
      thSort(a.school.name, b.school.name))
})

// 0812345678 → 081-234-5678 (ใช้แสดงผลเท่านั้น ลิงก์โทรใช้ตัวเลขล้วนผ่าน telHref)
const fmtPhone = p => {
  const d = digits(p)
  return d.length === 10 ? `${d.slice(0, 3)}-${d.slice(3, 6)}-${d.slice(6)}` : p
}

// ─── เพิ่ม/แก้ไขผู้บริหาร (ฟอร์มเดียวกัน) ───
// แก้ตรงตาราง — RLS "principals: write" + trigger guard_principal_privacy (migration 105) คุมสิทธิ์
// ศน. แตะ visibility/อีเมล/ไลน์/รูป ไม่ได้ ทุกการแก้ไขถูกบันทึกลง school_principal_logs
const schoolOpts = ref([])
const formOpen = ref(false)
const form     = ref(null)      // { id|null, school_id, name, position, phone }
const formErr  = ref('')
const saving   = ref(false)
async function loadSchools() {
  if (schoolOpts.value.length) return
  const { data } = await supabase.from('schools').select('id, name, district, school_group').eq('is_active', true)
  schoolOpts.value = (data || []).sort((a, b) => thSort(a.district, b.district) || thSort(a.name, b.name))
}
function openForm(r = null) {
  // ระบุทีละช่อง ไม่ใช้ {...ค่าเริ่มต้น, ...r} (ค่า null จากแถวทับค่าเริ่มต้น)
  form.value = r
    ? { id: r.id, school_id: r.school_id, name: r.name, position: r.position, phone: r.phone || '' }
    : { id: null, school_id: '', name: '', position: 'รองผู้อำนวยการ', phone: '' }
  formErr.value = ''
  formOpen.value = true
  loadSchools()
}
function closeForm() { formOpen.value = false }
const positionOpts = computed(() =>
  form.value?.position && !POSITIONS.includes(form.value.position) ? [...POSITIONS, form.value.position] : POSITIONS)
const editingRow = computed(() => form.value?.id ? rows.value.find(x => x.id === form.value.id) : null)

async function nextSortOrder(schoolId) {
  const { data: last } = await supabase.from('school_principals').select('sort_order')
    .eq('school_id', schoolId).order('sort_order', { ascending: false }).limit(1)
  return (last?.[0]?.sort_order ?? -1) + 1
}
async function saveForm() {
  const f = form.value
  const name = f.name.trim().replace(/\s+/g, ' ')
  const phone = digits(f.phone)
  if (!f.school_id || !name) { formErr.value = 'เลือกโรงเรียนและกรอกชื่อ'; return }
  if (phone && !/^0\d{8,9}$/.test(phone)) { formErr.value = 'เบอร์โทรไม่ถูกต้อง (ต้องขึ้นต้น 0 และมี 9-10 หลัก)'; return }
  saving.value = true; formErr.value = ''
  const row = editingRow.value
  const payload = { school_id: f.school_id, name, position: f.position, phone: phone || null }
  // ย้ายโรงเรียน/เพิ่มใหม่ → ต่อท้ายลำดับของโรงเรียนนั้น
  if (!row || row.school_id !== f.school_id) payload.sort_order = await nextSortOrder(f.school_id)
  const q = row
    ? supabase.from('school_principals').update(payload).eq('id', row.id)
    : supabase.from('school_principals').insert({ ...payload, visibility: { phone: false, email: false, line: false } })
  const { data, error } = await q.select('id, school_id, name, position, phone, visibility').single()
  saving.value = false
  if (error) { formErr.value = error.code === 'PGRST116' ? 'ไม่มีสิทธิ์แก้ไขรายการนี้' : error.message; return }
  const sc = schoolOpts.value.find(x => x.id === data.school_id)
  const school = { name: sc.name, district: sc.district, school_group: sc.school_group, is_active: true }
  if (row) Object.assign(row, data, { school })
  else rows.value.push({ ...data, school })
  formOpen.value = false
  if (logsOpen.value) loadLogs()
}

async function removePrincipal(r) {
  const res = await Swal.fire({
    icon: 'warning', title: 'ลบผู้บริหารออกจากระบบ?',
    html: `<b>${escapeHtml(r.name)}</b><br><span style="font-size:13px">${escapeHtml(r.position)} · ${escapeHtml(r.school.name)}</span><br><br>
      <span style="font-size:13px;color:#64748b">จะหายจากสมุดโทรศัพท์และหน้าผู้บริหารสาธารณะ<br>ถ้าแค่ย้ายโรงเรียน ให้กด "แก้ไข" แล้วเปลี่ยนโรงเรียนแทน</span>`,
    showCancelButton: true, confirmButtonText: 'ลบ', cancelButtonText: 'ยกเลิก', confirmButtonColor: '#dc2626',
  })
  if (!res.isConfirmed) return
  const { data, error } = await supabase.from('school_principals').delete().eq('id', r.id).select('id')
  if (error || !data?.length) {
    Swal.fire({ icon: 'error', title: 'ลบไม่สำเร็จ', text: error?.message || 'ไม่มีสิทธิ์ลบรายการนี้' }); return
  }
  rows.value = rows.value.filter(x => x.id !== r.id)
  formOpen.value = false
  if (logsOpen.value) loadLogs()
}
const escapeHtml = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]))

function onKey(e) { if (e.key === 'Escape' && formOpen.value) closeForm() }
onMounted(() => window.addEventListener('keydown', onKey))
onUnmounted(() => window.removeEventListener('keydown', onKey))

// ─── ประวัติการแก้ไข (school_principal_logs — อ่านได้เฉพาะผู้ดูแลสมุดโทรศัพท์) ───
const logsOpen    = ref(false)
const logs        = ref([])
const logsLoading = ref(false)
async function loadLogs() {
  logsLoading.value = true
  const { data } = await supabase.from('school_principal_logs')
    .select('id, action, changed_by, old_data, new_data, created_at')
    .order('created_at', { ascending: false }).limit(100)
  const ids = [...new Set((data || []).map(l => l.changed_by).filter(Boolean))]
  const names = {}
  if (ids.length) {
    const { data: ps } = await supabase.from('profiles').select('id, full_name, email').in('id', ids)
    for (const p of ps || []) names[p.id] = p.full_name || p.email
  }
  logs.value = (data || []).map(l => ({ ...l, who: names[l.changed_by] || (l.changed_by ? 'ไม่ทราบชื่อ' : 'ระบบ') }))
  logsLoading.value = false
}
function toggleLogs() {
  logsOpen.value = !logsOpen.value
  if (logsOpen.value) loadLogs()
}
const showPhone = p => p ? fmtPhone(p) : '(ไม่มี)'
// สรุปการเปลี่ยนแปลงเป็นข้อความสั้น ๆ
function logLines(l) {
  const o = l.old_data || {}, n = l.new_data || {}
  if (l.action === 'insert') return [`เพิ่ม ${n.position} · ${n.school_name || '-'}${n.phone ? ' · ' + fmtPhone(n.phone) : ''}`]
  if (l.action === 'delete') return [`ลบออก (${o.position} · ${o.school_name || '-'}${o.phone ? ' · ' + fmtPhone(o.phone) : ''})`]
  const out = []
  if (o.name !== n.name) out.push(`ชื่อ ${o.name} → ${n.name}`)
  if (o.position !== n.position) out.push(`ตำแหน่ง ${o.position} → ${n.position}`)
  if (o.school_id !== n.school_id) out.push(`ย้าย ${o.school_name || '-'} → ${n.school_name || '-'}`)
  if (o.phone !== n.phone) out.push(`เบอร์ ${showPhone(o.phone)} → ${showPhone(n.phone)}`)
  return out.length ? out : ['แก้ไข']
}
const logName = l => (l.new_data || l.old_data || {}).name

async function copyPhone(r) {
  try {
    await navigator.clipboard.writeText(digits(r.phone))
  } catch {
    const ta = document.createElement('textarea')
    ta.value = digits(r.phone)
    document.body.appendChild(ta); ta.select(); document.execCommand('copy'); ta.remove()
  }
  copiedId.value = r.id
  setTimeout(() => { if (copiedId.value === r.id) copiedId.value = null }, 1500)
}
</script>

<template>
  <div class="space-y-4">
    <div>
      <h1 class="text-xl font-black text-slate-800">สมุดโทรศัพท์ผู้บริหาร</h1>
      <p class="text-xs text-slate-500 mt-0.5">เฉพาะเจ้าหน้าที่ที่เข้าสู่ระบบ (แก้ไขได้เฉพาะแอดมินและผู้ที่ได้รับสิทธิ์) — เบอร์จะไม่แสดงบนหน้าเว็บสาธารณะ ยกเว้นผู้บริหารเลือกเปิดเอง</p>
    </div>

    <div class="glass-card p-3 flex flex-wrap items-center gap-2">
      <!-- ไม่ใช้ v-model: Vue รอจบ IME composition ก่อนอัปเดต คีย์บอร์ดไทยบนมือถือเลยไม่กรองระหว่างพิมพ์ -->
      <input :value="searchQ" @input="searchQ = $event.target.value" type="search" enterkeyhint="search" autocomplete="off"
        placeholder="ค้นหาชื่อผู้บริหาร / โรงเรียน / เบอร์"
        class="flex-1 min-w-[200px] px-3 py-2 rounded-xl border border-slate-200 text-sm bg-white focus:outline-none focus:border-primary"/>
      <select v-model="filterDistrict" @change="onDistrictChange"
        class="px-3 py-2 rounded-xl border border-slate-200 text-sm bg-white focus:outline-none focus:border-primary">
        <option value="all">ทุกอำเภอ</option>
        <option v-for="d in districts" :key="d" :value="d">{{ d }}</option>
      </select>
      <select v-model="filterGroup"
        class="px-3 py-2 rounded-xl border border-slate-200 text-sm bg-white focus:outline-none focus:border-primary">
        <option value="all">ทุกศูนย์เครือข่าย</option>
        <option v-for="g in groups" :key="g" :value="g">{{ g }}</option>
      </select>
      <select v-model="filterPos"
        class="px-3 py-2 rounded-xl border border-slate-200 text-sm bg-white focus:outline-none focus:border-primary">
        <option value="all">ทุกตำแหน่ง</option>
        <option v-for="p in positions" :key="p" :value="p">{{ p }}</option>
      </select>
      <label class="flex items-center gap-1.5 text-xs text-slate-600 select-none">
        <input v-model="onlyPhone" type="checkbox" class="rounded"/> เฉพาะที่มีเบอร์
      </label>
      <span class="text-xs text-slate-400 ml-auto">{{ filtered.length }} รายการ</span>
    </div>

    <div v-if="canEdit" class="flex flex-wrap gap-2">
      <button type="button" @click="openForm()" data-testid="open-add"
        class="px-4 py-2 rounded-xl bg-emerald-600 text-white text-sm font-bold">+ เพิ่มผู้บริหารคนใหม่</button>
      <button type="button" @click="toggleLogs" data-testid="toggle-logs"
        class="px-4 py-2 rounded-xl bg-white border border-slate-200 text-slate-600 text-sm font-bold">
        {{ logsOpen ? 'ซ่อนประวัติการแก้ไข' : 'ประวัติการแก้ไข' }}
      </button>
    </div>

    <!-- ประวัติการแก้ไข 100 รายการล่าสุด -->
    <div v-if="canEdit && logsOpen" class="glass-card p-3" data-testid="logs-panel">
      <div class="text-sm font-bold text-slate-700 mb-2">ประวัติการแก้ไข (100 รายการล่าสุด)</div>
      <div v-if="logsLoading" class="text-xs text-slate-400 py-4 text-center">กำลังโหลด...</div>
      <div v-else-if="!logs.length" class="text-xs text-slate-400 py-4 text-center">ยังไม่มีการแก้ไข</div>
      <ul v-else class="divide-y divide-slate-100 max-h-96 overflow-y-auto">
        <li v-for="l in logs" :key="l.id" class="py-2 text-xs">
          <div class="flex flex-wrap items-baseline gap-x-2">
            <span class="font-bold text-slate-700">{{ logName(l) }}</span>
            <span :class="l.action === 'delete' ? 'text-red-600' : l.action === 'insert' ? 'text-emerald-600' : 'text-slate-600'">
              {{ logLines(l).join(' · ') }}
            </span>
          </div>
          <div class="text-[11px] text-slate-400 mt-0.5">โดย {{ l.who }} · {{ fmtThaiDateTime(l.created_at) }}</div>
        </li>
      </ul>
    </div>

    <!-- ฟอร์มเพิ่ม/แก้ไข -->
    <div v-if="formOpen && form" class="fixed inset-0 z-50 bg-black/40 flex items-end sm:items-center justify-center p-0 sm:p-4" @click.self="closeForm">
      <div class="bg-white w-full sm:max-w-lg rounded-t-2xl sm:rounded-2xl p-4 space-y-3 max-h-[90vh] overflow-y-auto" data-testid="form-panel">
        <div class="text-base font-black text-slate-800">{{ form.id ? 'แก้ไขข้อมูลผู้บริหาร' : 'เพิ่มผู้บริหารคนใหม่' }}</div>
        <label class="block text-xs font-bold text-slate-600">โรงเรียน
          <select v-model="form.school_id" class="mt-1 w-full px-3 py-2 rounded-xl border border-slate-200 text-sm font-normal bg-white">
            <option value="">— เลือกโรงเรียน —</option>
            <option v-for="s in schoolOpts" :key="s.id" :value="s.id">อ.{{ s.district }} · {{ s.name }}</option>
          </select>
        </label>
        <p v-if="editingRow && form.school_id !== editingRow.school_id" class="text-[11px] text-amber-700 bg-amber-50 rounded-lg px-2 py-1">
          ย้ายจาก {{ editingRow.school.name }} ไปโรงเรียนที่เลือก
        </p>
        <label class="block text-xs font-bold text-slate-600">ชื่อ-นามสกุล (รวมคำนำหน้า)
          <input v-model="form.name" class="mt-1 w-full px-3 py-2 rounded-xl border border-slate-200 text-sm font-normal bg-white"/>
        </label>
        <div class="grid gap-3 sm:grid-cols-2">
          <label class="block text-xs font-bold text-slate-600">ตำแหน่ง
            <select v-model="form.position" class="mt-1 w-full px-3 py-2 rounded-xl border border-slate-200 text-sm font-normal bg-white">
              <option v-for="p in positionOpts" :key="p" :value="p">{{ p }}</option>
            </select>
          </label>
          <label class="block text-xs font-bold text-slate-600">เบอร์โทร (เว้นว่าง = ไม่มีเบอร์)
            <input v-model="form.phone" type="tel" inputmode="tel" placeholder="0812345678" @keyup.enter="saveForm"
              class="mt-1 w-full px-3 py-2 rounded-xl border border-slate-200 text-sm font-normal bg-white"/>
          </label>
        </div>
        <div v-if="formErr" class="text-xs text-red-600">{{ formErr }}</div>
        <div class="flex flex-wrap gap-2 pt-1">
          <button type="button" :disabled="saving" @click="saveForm" data-testid="save-form"
            class="px-4 py-2 rounded-xl bg-emerald-600 text-white text-sm font-bold disabled:opacity-50">{{ saving ? 'กำลังบันทึก...' : 'บันทึก' }}</button>
          <button type="button" @click="closeForm" class="px-4 py-2 rounded-xl bg-slate-100 text-slate-600 text-sm font-bold">ยกเลิก</button>
          <button v-if="editingRow" type="button" @click="removePrincipal(editingRow)" data-testid="delete-principal"
            class="ml-auto px-4 py-2 rounded-xl bg-red-50 text-red-600 text-sm font-bold">ลบผู้บริหาร</button>
        </div>
      </div>
    </div>

    <div v-if="loading" class="text-center py-16 text-slate-400 text-sm">กำลังโหลด...</div>
    <div v-else-if="!filtered.length" class="glass-card text-center py-16 text-slate-400 text-sm">ไม่พบรายการ</div>

    <!-- minmax(0,1fr) จำเป็น: ไม่งั้นคอลัมน์ขยายตามชื่อโรงเรียนที่ truncate (nowrap) จนล้นจอมือถือ ปุ่มโทรโดนตัด -->
    <div v-else class="grid gap-2 grid-cols-[minmax(0,1fr)] sm:grid-cols-2 xl:grid-cols-3">
      <div v-for="r in filtered" :key="r.id" class="glass-card p-3 flex items-center gap-3 min-w-0" data-testid="phonebook-row">
        <div class="min-w-0 flex-1">
          <div class="font-bold text-slate-800 text-sm truncate">{{ r.name }}</div>
          <div class="text-xs text-slate-500 truncate">{{ r.position }} · {{ r.school.name }}</div>
          <div class="text-[11px] text-slate-400 truncate">
            อ.{{ r.school.district }} · {{ r.school.school_group }}
            <span v-if="r.visibility?.phone" class="ml-1 text-emerald-600">· เปิดสาธารณะ</span>
          </div>
          <div v-if="r.phone" class="text-sm font-bold text-slate-700 mt-0.5 tabular-nums">{{ fmtPhone(r.phone) }}</div>
          <div v-else class="text-xs text-slate-400 mt-0.5">ยังไม่มีเบอร์</div>
        </div>
        <div class="flex flex-col gap-1.5 flex-shrink-0">
          <!-- ลิงก์ tel: ตรง ๆ (ตัวเลขล้วน) ใช้ได้ทั้ง Android และ iOS — ห้ามใช้ window.open/JS ยิงแทน -->
          <a v-if="r.phone" :href="`tel:${telHref(r.phone)}`"
            class="px-4 py-2 rounded-xl bg-emerald-600 text-white text-sm font-bold text-center active:bg-emerald-700">📞 โทร</a>
          <div class="flex gap-1 whitespace-nowrap">
            <button v-if="r.phone" type="button" @click="copyPhone(r)"
              class="flex-1 px-2 py-1 rounded-xl bg-slate-100 text-slate-600 text-[11px] font-bold">
              {{ copiedId === r.id ? 'คัดลอกแล้ว' : 'คัดลอก' }}
            </button>
            <button v-if="canEdit" type="button" @click="openForm(r)" data-testid="edit-principal"
              class="flex-1 px-2 py-1 rounded-xl bg-slate-100 text-slate-600 text-[11px] font-bold">{{ r.phone ? 'แก้ไข' : '+ เพิ่มเบอร์' }}</button>
          </div>
        </div>
      </div>
    </div>
  </div>
</template>
