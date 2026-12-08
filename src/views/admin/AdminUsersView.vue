<script setup>
import { ref, computed, onMounted } from 'vue'
import { supabase } from '../../supabase'
import Swal from 'sweetalert2'

const users    = ref([])
const loading  = ref(true)
const search   = ref('')
const filterRole = ref('all')
const filterStatus = ref('all')
const activeTab  = ref('all') // all | pending
const showModal  = ref(false)
const editUser   = ref(null)
const saving     = ref(false)

const roles = [
  { value: 'all',         label: 'ทุกสิทธิ์' },
  { value: 'admin',       label: 'ผู้ดูแลระบบ' },
  { value: 'supervisor',  label: 'ศึกษานิเทศก์' },
  { value: 'staff',       label: 'เจ้าหน้าที่' },
  { value: 'school',      label: 'ผู้แทนโรงเรียน' },
  { value: 'teacher',     label: 'ครู' },
]

const roleColor = { super_admin:'bg-red-100 text-red-700', admin:'bg-purple-100 text-purple-700', supervisor:'bg-blue-100 text-blue-700', staff:'bg-indigo-100 text-indigo-700', school:'bg-emerald-100 text-emerald-700', teacher:'bg-amber-100 text-amber-700' }
const roleLabel = { super_admin:'ผู้ดูแลสูงสุด', admin:'ผู้ดูแลระบบ', supervisor:'ศน.', staff:'เจ้าหน้าที่', school:'โรงเรียน', teacher:'ครู' }

onMounted(() => { fetchUsers(); fetchSchoolGroups() })

// ─── ศูนย์เครือข่ายที่ ศน. ดูแล (supervisor_school_groups — migration 0106) ─────
// ศน. แก้คำตอบ/ปลดล็อกแบบนิเทศของโรงเรียนในศูนย์เหล่านี้ได้ · แอดมินเท่านั้นที่เขียนตารางนี้ได้ (RLS)
const schoolGroupsByDistrict = ref([])   // [{ district, groups: [...] }]
const editGroups     = ref([])           // ศูนย์ที่ติ๊กอยู่ในโมดัล
const originalGroups = ref([])
async function fetchSchoolGroups() {
  const { data } = await supabase.from('schools').select('district, school_group').eq('is_active', true)
  const map = {}
  for (const r of data || []) {
    if (!r.school_group) continue
    ;(map[r.district || '-'] ||= new Set()).add(r.school_group)
  }
  schoolGroupsByDistrict.value = Object.keys(map).sort((a, b) => a.localeCompare(b, 'th'))
    .map(d => ({ district: d, groups: [...map[d]].sort((a, b) => a.localeCompare(b, 'th')) }))
}
async function loadUserGroups(id) {
  editGroups.value = []; originalGroups.value = []
  if (!id) return
  const { data } = await supabase.from('supervisor_school_groups').select('school_group').eq('profile_id', id)
  originalGroups.value = (data || []).map(r => r.school_group)
  editGroups.value = [...originalGroups.value]
}
async function saveUserGroups(id) {
  // ไม่ใช่ ศน. แล้ว → ล้างศูนย์ทิ้ง (สิทธิ์ใน DB ก็เช็ก role อยู่แล้ว แต่ไม่ให้ค้าง)
  const want = editUser.value.role === 'supervisor' ? editGroups.value : []
  const add = want.filter(g => !originalGroups.value.includes(g))
  const del = originalGroups.value.filter(g => !want.includes(g))
  if (add.length) {
    const { error } = await supabase.from('supervisor_school_groups').insert(add.map(g => ({ profile_id: id, school_group: g })))
    if (error) return error
  }
  if (del.length) {
    const { error } = await supabase.from('supervisor_school_groups').delete().eq('profile_id', id).in('school_group', del)
    if (error) return error
  }
  return null
}

async function fetchUsers() {
  loading.value = true
  const { data } = await supabase
    .from('profiles')
    .select('id, full_name, email, role, position, phone, school_name, is_approved, is_active, can_publish_supervision, can_manage_all_supervision, can_manage_documents, can_manage_awards, can_manage_videos, can_manage_nithet_plan, can_approve_nithet, can_manage_phonebook, created_at, last_login_at')
    .order('created_at', { ascending: false })
  users.value  = data || []
  loading.value = false
}

const pendingUsers = computed(() => users.value.filter(u => !u.is_approved && u.role === 'teacher'))

const filteredUsers = computed(() => {
  let list = activeTab.value === 'pending' ? pendingUsers.value : users.value
  if (filterRole.value !== 'all') list = list.filter(u => u.role === filterRole.value)
  const q = search.value.trim().toLowerCase()
  if (q) list = list.filter(u =>
    (u.full_name||'').toLowerCase().includes(q) ||
    (u.email||'').toLowerCase().includes(q) ||
    (u.school_name||'').toLowerCase().includes(q)
  )
  return list
})

function openEdit(user = null) {
  editUser.value = user
    ? { ...user }
    : { full_name: '', email: '', role: 'teacher', position: '', phone: '', school_name: '', is_approved: true, is_active: true }
  showModal.value = true
  loadUserGroups(user?.id)
}

async function saveUser() {
  saving.value = true
  if (editUser.value.id) {
    const { error } = await supabase.from('profiles').update({
      full_name:                editUser.value.full_name,
      role:                     editUser.value.role,
      position:                 editUser.value.position,
      phone:                    editUser.value.phone,
      school_name:              editUser.value.school_name,
      is_approved:              editUser.value.is_approved,
      is_active:                editUser.value.is_active,
      can_publish_supervision:  editUser.value.can_publish_supervision || false,
      can_manage_all_supervision: editUser.value.can_manage_all_supervision || false,
      can_manage_documents:     editUser.value.can_manage_documents || false,
      can_manage_awards:        editUser.value.can_manage_awards || false,
      can_manage_videos:        editUser.value.can_manage_videos || false,
      can_manage_nithet_plan:   editUser.value.can_manage_nithet_plan || false,
      can_approve_nithet:       editUser.value.can_approve_nithet || false,
      can_manage_phonebook:     editUser.value.can_manage_phonebook || false,
    }).eq('id', editUser.value.id)
    if (error) { Swal.fire({ icon:'error', title:'ผิดพลาด', text: error.message }); saving.value = false; return }
    const gErr = await saveUserGroups(editUser.value.id)
    if (gErr) { Swal.fire({ icon:'error', title:'บันทึกศูนย์ที่ดูแลไม่สำเร็จ', text: gErr.message }); saving.value = false; return }
  }
  saving.value = false
  showModal.value = false
  await fetchUsers()
  Swal.fire({ icon:'success', title:'บันทึกสำเร็จ', showConfirmButton: false, timer: 1500 })
}

async function approveUser(user) {
  const { error } = await supabase.from('profiles').update({ is_approved: true, approved_at: new Date().toISOString() }).eq('id', user.id)
  if (!error) { await fetchUsers(); Swal.fire({ icon:'success', title:`อนุมัติ ${user.full_name || user.email} แล้ว`, showConfirmButton:false, timer:1500 }) }
}

async function rejectUser(user) {
  const { value: reason } = await Swal.fire({ title: 'เหตุผลที่ปฏิเสธ', input: 'text', inputPlaceholder: 'ระบุเหตุผล (ไม่บังคับ)', showCancelButton: true, confirmButtonText: 'ปฏิเสธ', cancelButtonText: 'ยกเลิก', confirmButtonColor: '#ef4444' })
  if (reason !== undefined) {
    await supabase.from('profiles').update({ is_approved: false, is_active: false, reject_reason: reason || '' }).eq('id', user.id)
    await fetchUsers()
  }
}

async function toggleActive(user) {
  await supabase.from('profiles').update({ is_active: !user.is_active }).eq('id', user.id)
  user.is_active = !user.is_active
}

async function resetPassword(user) {
  const { value: password } = await Swal.fire({
    title: 'รีเซ็ตรหัสผ่าน',
    html: `<span class="text-sm">ผู้ใช้: <b>${user.full_name || user.email}</b></span>`,
    input: 'text',
    inputPlaceholder: 'รหัสผ่านใหม่ (อย่างน้อย 8 ตัวอักษร)',
    showCancelButton: true,
    confirmButtonText: 'รีเซ็ต',
    cancelButtonText: 'ยกเลิก',
    confirmButtonColor: '#ef4444',
    inputValidator: (v) => (!v || v.length < 8) ? 'รหัสผ่านต้องมีอย่างน้อย 8 ตัวอักษร' : undefined,
  })
  if (!password) return

  const { data, error } = await supabase.functions.invoke('admin-users', {
    body: { action: 'reset_password', user_id: user.id, new_password: password },
  })
  if (error || data?.error) {
    Swal.fire({ icon: 'error', title: 'ไม่สำเร็จ', text: data?.error || error.message })
  } else {
    Swal.fire({ icon: 'success', title: 'รีเซ็ตสำเร็จ', html: `รหัสผ่านใหม่: <b>${password}</b>`, showConfirmButton: true })
  }
}

function formatDate(iso) {
  if (!iso) return '—'
  return new Date(iso).toLocaleDateString('th-TH', { day:'numeric', month:'short', year:'numeric' })
}
</script>

<template>
  <div class="font-sarabun space-y-5">

    <!-- Header -->
    <div class="flex items-center justify-between flex-wrap gap-3">
      <div>
        <h1 class="text-2xl font-extrabold text-slate-900 flex items-center gap-2"><SvgIcon name="users" class="w-6 h-6 text-primary"/> จัดการผู้ใช้</h1>
        <p class="text-slate-500 text-sm mt-0.5">ผู้ใช้ทั้งหมด {{ users.length }} คน · รออนุมัติ {{ pendingUsers.length }} คน</p>
      </div>
      <button @click="openEdit()"
        class="flex items-center gap-2 bg-blue-600 hover:bg-blue-700 text-white text-sm font-bold px-5 py-2.5 rounded-xl shadow-md hover:-translate-y-0.5 transition-all">
        ➕ เพิ่มผู้ใช้
      </button>
    </div>

    <!-- Tabs -->
    <div class="flex gap-2">
      <button v-for="t in [{ key:'all', label:`ทั้งหมด (${users.length})` }, { key:'pending', label:`รออนุมัติ (${pendingUsers.length})` }]"
        :key="t.key" @click="activeTab = t.key"
        :class="['px-4 py-2 rounded-xl text-sm font-bold transition-all',
          activeTab === t.key ? 'bg-blue-600 text-white shadow-md' : 'bg-white text-slate-600 border border-slate-200 hover:border-blue-300']">
        {{ t.label }}
        <span v-if="t.key==='pending' && pendingUsers.length > 0" class="ml-1.5 w-4 h-4 bg-red-500 text-white text-[9px] rounded-full inline-flex items-center justify-center">{{ pendingUsers.length }}</span>
      </button>
    </div>

    <!-- Filters -->
    <div class="flex flex-wrap gap-3">
      <div class="relative flex-1 min-w-48">
        <svg class="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-slate-400" fill="none" stroke="currentColor" viewBox="0 0 24 24">
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M21 21l-6-6m2-5a7 7 0 11-14 0 7 7 0 0114 0"/>
        </svg>
        <input v-model="search" type="text" placeholder="ค้นหาชื่อ อีเมล โรงเรียน..."
          class="w-full pl-9 pr-4 py-2.5 border border-slate-200 rounded-xl text-sm focus:outline-none focus:ring-2 focus:ring-blue-200 bg-white"/>
      </div>
      <select v-model="filterRole" class="px-4 py-2.5 border border-slate-200 rounded-xl text-sm focus:outline-none focus:ring-2 focus:ring-blue-200 bg-white font-medium text-slate-600">
        <option v-for="r in roles" :key="r.value" :value="r.value">{{ r.label }}</option>
      </select>
    </div>

    <!-- Table -->
    <div class="glass-card !rounded-3xl overflow-hidden">
      <div v-if="loading" class="p-8 flex justify-center">
        <div class="animate-spin rounded-full h-8 w-8 border-b-2 border-blue-600"></div>
      </div>
      <div v-else-if="filteredUsers.length === 0" class="py-16 text-center text-slate-400">
        <div class="text-5xl mb-3">👤</div>
        <p class="font-bold">ไม่พบผู้ใช้</p>
      </div>
      <div v-else class="overflow-x-auto">
        <table class="w-full text-sm">
          <thead class="bg-slate-50 border-b border-slate-100">
            <tr>
              <th class="text-left px-5 py-3 text-xs font-bold text-slate-500 uppercase tracking-wide">ผู้ใช้</th>
              <th class="text-left px-4 py-3 text-xs font-bold text-slate-500 uppercase tracking-wide hidden md:table-cell">สิทธิ์</th>
              <th class="text-left px-4 py-3 text-xs font-bold text-slate-500 uppercase tracking-wide hidden lg:table-cell">สมัครวันที่</th>
              <th class="text-left px-4 py-3 text-xs font-bold text-slate-500 uppercase tracking-wide">สถานะ</th>
              <th class="px-4 py-3"></th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-50">
            <tr v-for="u in filteredUsers" :key="u.id" class="hover:bg-slate-50 transition-colors">
              <td class="px-5 py-4">
                <div class="flex items-center gap-3">
                  <div class="w-9 h-9 rounded-xl bg-blue-100 flex items-center justify-center text-sm font-extrabold text-blue-600 flex-shrink-0">
                    {{ (u.full_name || u.email || 'U')[0].toUpperCase() }}
                  </div>
                  <div>
                    <p class="font-bold text-slate-800">{{ u.full_name || '(ไม่ระบุ)' }}</p>
                    <p class="text-xs text-slate-400">{{ u.email }}</p>
                    <p v-if="u.school_name" class="text-xs text-slate-400">🏫 {{ u.school_name }}</p>
                  </div>
                </div>
              </td>
              <td class="px-4 py-4 hidden md:table-cell">
                <span :class="['text-xs font-bold px-2.5 py-1 rounded-full', roleColor[u.role] || 'bg-slate-100 text-slate-600']">
                  {{ roleLabel[u.role] || u.role }}
                </span>
              </td>
              <td class="px-4 py-4 text-xs text-slate-400 hidden lg:table-cell">{{ formatDate(u.created_at) }}</td>
              <td class="px-4 py-4">
                <div class="flex flex-col gap-1">
                  <span :class="['text-[10px] font-bold px-2 py-0.5 rounded-full w-fit',
                    u.is_approved ? 'bg-emerald-100 text-emerald-700' : 'bg-amber-100 text-amber-700']">
                    {{ u.is_approved ? '✅ อนุมัติแล้ว' : '⏳ รออนุมัติ' }}
                  </span>
                  <span :class="['text-[10px] font-bold px-2 py-0.5 rounded-full w-fit',
                    u.is_active ? 'bg-slate-100 text-slate-500' : 'bg-red-100 text-red-600']">
                    {{ u.is_active ? 'เปิดใช้งาน' : '🚫 ปิดใช้งาน' }}
                  </span>
                </div>
              </td>
              <td class="px-4 py-4">
                <div class="flex items-center gap-1 justify-end">
                  <!-- Approve/Reject (pending teachers) -->
                  <template v-if="!u.is_approved && u.role === 'teacher'">
                    <button @click="approveUser(u)" class="text-xs font-bold bg-emerald-100 text-emerald-700 hover:bg-emerald-200 px-3 py-1.5 rounded-lg transition-colors">✅ อนุมัติ</button>
                    <button @click="rejectUser(u)"  class="text-xs font-bold bg-red-100 text-red-600 hover:bg-red-200 px-3 py-1.5 rounded-lg transition-colors">❌</button>
                  </template>
                  <!-- Edit -->
                  <button @click="openEdit(u)" class="text-xs font-bold text-slate-600 hover:text-blue-700 bg-slate-100 hover:bg-blue-50 px-3 py-1.5 rounded-lg transition-colors">✏️ แก้ไข</button>
                  <!-- Reset password -->
                  <button @click="resetPassword(u)" class="text-xs font-bold text-slate-600 hover:text-amber-700 bg-slate-100 hover:bg-amber-50 px-3 py-1.5 rounded-lg transition-colors">🔑 รีเซ็ต</button>
                  <!-- Toggle active -->
                  <button @click="toggleActive(u)" :class="['text-xs font-bold px-2 py-1.5 rounded-lg transition-colors', u.is_active ? 'text-slate-400 hover:text-red-500 hover:bg-red-50' : 'text-emerald-600 hover:bg-emerald-50']">
                    {{ u.is_active ? '🚫' : '✅' }}
                  </button>
                </div>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>

    <!-- Edit Modal -->
    <Transition enter-active-class="transition duration-200" enter-from-class="opacity-0" enter-to-class="opacity-100">
      <div v-if="showModal" class="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/50 backdrop-blur-sm">
        <div class="glass-panel rounded-3xl w-full max-w-lg max-h-[90vh] flex flex-col overflow-hidden">
          <h2 class="text-xl font-extrabold text-slate-900 px-6 md:px-8 pt-6 md:pt-8 pb-5 flex-shrink-0">{{ editUser?.id ? '✏️ แก้ไขผู้ใช้' : '➕ เพิ่มผู้ใช้' }}</h2>
          <div class="space-y-4 flex-1 overflow-y-auto px-6 md:px-8">
            <div>
              <label class="block text-xs font-bold text-slate-500 uppercase tracking-wider mb-1.5">ชื่อ-สกุล</label>
              <input v-model="editUser.full_name" type="text" placeholder="นายสมชาย ใจดี"
                class="w-full px-4 py-2.5 border border-slate-200 rounded-xl text-sm focus:outline-none focus:ring-2 focus:ring-blue-200"/>
            </div>
            <div>
              <label class="block text-xs font-bold text-slate-500 uppercase tracking-wider mb-1.5">อีเมล</label>
              <input v-model="editUser.email" type="email" :disabled="!!editUser.id" placeholder="email@example.com"
                :class="['w-full px-4 py-2.5 border rounded-xl text-sm focus:outline-none focus:ring-2 focus:ring-blue-200', editUser.id ? 'border-slate-100 bg-slate-50 text-slate-400' : 'border-slate-200']"/>
            </div>
            <div class="grid grid-cols-2 gap-3">
              <div>
                <label class="block text-xs font-bold text-slate-500 uppercase tracking-wider mb-1.5">สิทธิ์</label>
                <select v-model="editUser.role" class="w-full px-4 py-2.5 border border-slate-200 rounded-xl text-sm focus:outline-none focus:ring-2 focus:ring-blue-200 bg-white">
                  <option value="admin">ผู้ดูแลระบบ</option>
                  <option value="supervisor">ศึกษานิเทศก์</option>
                  <option value="staff">เจ้าหน้าที่</option>
                  <option value="school">ผู้แทนโรงเรียน</option>
                  <option value="teacher">ครู</option>
                </select>
              </div>
              <div>
                <label class="block text-xs font-bold text-slate-500 uppercase tracking-wider mb-1.5">ตำแหน่ง</label>
                <input v-model="editUser.position" type="text" placeholder="ศน.ชพ."
                  class="w-full px-4 py-2.5 border border-slate-200 rounded-xl text-sm focus:outline-none focus:ring-2 focus:ring-blue-200"/>
              </div>
            </div>
            <div>
              <label class="block text-xs font-bold text-slate-500 uppercase tracking-wider mb-1.5">โรงเรียน (ถ้ามี)</label>
              <input v-model="editUser.school_name" type="text" placeholder="โรงเรียน..."
                class="w-full px-4 py-2.5 border border-slate-200 rounded-xl text-sm focus:outline-none focus:ring-2 focus:ring-blue-200"/>
            </div>
            <div class="flex gap-4">
              <label class="flex items-center gap-2 cursor-pointer">
                <input v-model="editUser.is_approved" type="checkbox" class="w-4 h-4 accent-blue-600"/>
                <span class="text-sm font-medium text-slate-700">อนุมัติแล้ว</span>
              </label>
              <label class="flex items-center gap-2 cursor-pointer">
                <input v-model="editUser.is_active" type="checkbox" class="w-4 h-4 accent-blue-600"/>
                <span class="text-sm font-medium text-slate-700">เปิดใช้งาน</span>
              </label>
            </div>
            <!-- Supervision publish permission -->
            <div class="pt-2 border-t border-slate-100">
              <label class="flex items-center gap-2 cursor-pointer">
                <input v-model="editUser.can_publish_supervision" type="checkbox" class="w-4 h-4 accent-indigo-600"/>
                <div>
                  <p class="text-sm font-medium text-slate-700">อนุญาตสร้างและเผยแพร่แบบนิเทศ</p>
                  <p class="text-xs text-slate-400">เปิดให้ staff สามารถเผยแพร่แบบนิเทศได้เอง</p>
                </div>
              </label>
              <!-- ผู้ดูแลแบบนิเทศทั้งหมด (migration 103) — เฉพาะงานแบบนิเทศ ไม่ได้เป็นแอดมินทั้งระบบ -->
              <label class="flex items-center gap-2 cursor-pointer mt-3">
                <input v-model="editUser.can_manage_all_supervision" type="checkbox" class="w-4 h-4 accent-indigo-600"/>
                <div>
                  <p class="text-sm font-medium text-slate-700">ผู้ดูแลแบบนิเทศทั้งหมด</p>
                  <p class="text-xs text-slate-400">เห็นและแก้ไขแบบนิเทศของทุกคนได้เหมือนแอดมิน (เฉพาะเมนูแบบนิเทศ)</p>
                </div>
              </label>
            </div>
            <!-- ศูนย์เครือข่ายที่ดูแล (เฉพาะ ศน. · migration 0106) -->
            <div v-if="editUser.role === 'supervisor' && editUser.id" class="pt-2 border-t border-slate-100">
              <p class="text-sm font-medium text-slate-700">ศูนย์เครือข่ายที่ดูแล
                <span class="text-xs font-normal text-slate-400">({{ editGroups.length }} ศูนย์)</span></p>
              <p class="text-xs text-slate-400 mb-2">ดูผลแบบนิเทศของศูนย์ตัวเองเป็นค่าเริ่มต้น แก้คำตอบ และปลดล็อกให้โรงเรียนในศูนย์ส่งใหม่ได้</p>
              <div class="space-y-2 max-h-56 overflow-y-auto pr-1">
                <div v-for="d in schoolGroupsByDistrict" :key="d.district">
                  <p class="text-[11px] font-bold text-slate-500 mb-1">อ.{{ d.district }}</p>
                  <div class="flex flex-wrap gap-1.5">
                    <label v-for="g in d.groups" :key="g"
                      :class="['flex items-center gap-1.5 px-2.5 py-1 rounded-lg border text-xs cursor-pointer transition-colors',
                        editGroups.includes(g) ? 'border-indigo-400 bg-indigo-50 text-indigo-700 font-bold' : 'border-slate-200 text-slate-600 hover:bg-slate-50']">
                      <input v-model="editGroups" :value="g" type="checkbox" class="w-3.5 h-3.5 accent-indigo-600"/>
                      {{ g }}
                    </label>
                  </div>
                </div>
              </div>
            </div>
            <!-- Document/registrar permission -->
            <div class="pt-2 border-t border-slate-100">
              <label class="flex items-center gap-2 cursor-pointer">
                <input v-model="editUser.can_manage_documents" type="checkbox" class="w-4 h-4 accent-indigo-600"/>
                <div>
                  <p class="text-sm font-medium text-slate-700">สิทธิ์ธุรการ (จัดการงานเอกสาร)</p>
                  <p class="text-xs text-slate-400">เปิดให้มอบหมาย/ติดตาม/ปิดงานเอกสารในระบบธุรการได้</p>
                </div>
              </label>
            </div>
            <!-- ผู้ดูแลสมุดโทรศัพท์ผู้บริหาร (migration 105 · is_phonebook_manager()) -->
            <div class="pt-2 border-t border-slate-100">
              <label class="flex items-center gap-2 cursor-pointer">
                <input v-model="editUser.can_manage_phonebook" type="checkbox" class="w-4 h-4 accent-indigo-600"/>
                <div>
                  <p class="text-sm font-medium text-slate-700">จัดการสมุดโทรศัพท์ผู้บริหาร</p>
                  <p class="text-xs text-slate-400">เพิ่ม/แก้ชื่อ ตำแหน่ง เบอร์ ย้ายโรงเรียน และลบผู้บริหารได้ (ทุกการแก้ไขถูกบันทึกประวัติ)</p>
                </div>
              </label>
            </div>
            <!-- Awards permission — "ผู้ได้รับมอบหมาย" ที่ไม่ใช่ ศน. แต่ให้กรอกรางวัลแทนได้
                 ต้องตรงกับ can_manage_all_awards() และ trigger awards_before_insert ใน migration 0063 -->
            <div class="pt-2 border-t border-slate-100">
              <label class="flex items-center gap-2 cursor-pointer">
                <input v-model="editUser.can_manage_awards" type="checkbox" class="w-4 h-4 accent-indigo-600"/>
                <div>
                  <p class="text-sm font-medium text-slate-700">สิทธิ์บันทึกผลงานและรางวัลแทนผู้อื่น</p>
                  <p class="text-xs text-slate-400">กรอกรางวัลให้โรงเรียน/ครูได้ และบันทึกแล้วขึ้นทันทีไม่ต้องรออนุมัติ</p>
                </div>
              </label>
            </div>
            <!-- Videos permission — ต้องตรงกับ can_manage_all_videos() ใน migration 0071 -->
            <div class="pt-2 border-t border-slate-100">
              <label class="flex items-center gap-2 cursor-pointer">
                <input v-model="editUser.can_manage_videos" type="checkbox" class="w-4 h-4 accent-indigo-600"/>
                <div>
                  <p class="text-sm font-medium text-slate-700">สิทธิ์จัดการวีดิทัศน์ของผู้อื่น</p>
                  <p class="text-xs text-slate-400">แก้ไข/ลบคลิปของคนอื่นได้ (การอนุมัติยังเป็นสิทธิ์ของผู้ดูแลและ ศน. เท่านั้น)</p>
                </div>
              </label>
            </div>
            <!-- แผนการนิเทศ — ต้องตรงกับ can_manage_nithet_plan() และ trigger nithet_events_order_guard ใน migration 0076 -->
            <div class="pt-2 border-t border-slate-100">
              <label class="flex items-center gap-2 cursor-pointer">
                <input v-model="editUser.can_manage_nithet_plan" type="checkbox" class="w-4 h-4 accent-indigo-600"/>
                <div>
                  <p class="text-sm font-medium text-slate-700">กำหนดแผนการนิเทศ (เลขคำสั่ง)</p>
                  <p class="text-xs text-slate-400">กรอกเลขที่คำสั่ง/ลิงก์คำสั่ง/ประเด็นย่อยในปฏิทินนิเทศได้ (ศน. คนอื่นยังสร้างนัดหมายของตัวเองได้ปกติ)</p>
                </div>
              </label>
            </div>
            <!-- ผอ.กลุ่มนิเทศ — ต้องตรงกับเช็คสิทธิ์ใน RPC acknowledge_nithet_visit ใน migration 0078 -->
            <div class="pt-2 border-t border-slate-100">
              <label class="flex items-center gap-2 cursor-pointer">
                <input v-model="editUser.can_approve_nithet" type="checkbox" class="w-4 h-4 accent-indigo-600"/>
                <div>
                  <p class="text-sm font-medium text-slate-700">รับทราบบันทึกการนิเทศ (ผอ.กลุ่ม)</p>
                  <p class="text-xs text-slate-400">กดรับทราบ + ให้ข้อเสนอแนะบันทึกของ ศน. ได้ — ต้องรับทราบก่อนบันทึกนั้นถึงจะพิมพ์รายงานได้</p>
                </div>
              </label>
            </div>
          </div>
          <div class="flex gap-3 px-6 md:px-8 pt-4 pb-6 md:pb-8 flex-shrink-0">
            <button @click="saveUser" :disabled="saving"
              class="flex-1 bg-blue-600 hover:bg-blue-700 text-white text-sm font-bold py-3 rounded-xl transition-colors shadow-md">
              {{ saving ? 'กำลังบันทึก...' : '💾 บันทึก' }}
            </button>
            <button @click="showModal = false" class="px-5 py-3 border border-slate-200 rounded-xl text-sm font-bold text-slate-600 hover:bg-slate-50 transition-colors">
              ยกเลิก
            </button>
          </div>
        </div>
      </div>
    </Transition>

  </div>
</template>

<style scoped>
.font-sarabun { font-family: 'Sarabun', sans-serif; }
</style>
