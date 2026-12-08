<script setup>
/**
 * SupervisionStatusPanel — กล่อง "ดูสถานะโรงเรียน" ของแบบนิเทศในหน้าแรก
 * ข้อมูลจาก RPC get_supervision_status_public (migration 0106 เพิ่ม district/school_group ต่อโรงเรียน)
 * กรองอำเภอ → ศูนย์ + ค้นชื่อ · แต่ละปุ่มบอก ส่งแล้ว/ทั้งหมด · รายชื่อแยกกลุ่มตามศูนย์
 * โหลดแบบ async จาก HomeView (index.js ใกล้เพดาน PWA 2 MiB)
 */
import { ref, computed } from 'vue'

const props = defineProps({
  status: { type: Object, required: true },   // { total, responded, responded_schools, pending_schools }
})

const district = ref('')
const group    = ref('')
const q        = ref('')
const show     = ref('all')   // all | done | pending

const thSort = (a, b) => a.localeCompare(b, 'th')

const schools = computed(() => [
  ...(props.status.responded_schools || []).map(s => ({ ...s, done: true })),
  ...(props.status.pending_schools   || []).map(s => ({ ...s, done: false })),
])
// RPC เวอร์ชันเก่า (ก่อน 0106) ไม่มีอำเภอ/ศูนย์ → ซ่อนตัวกรอง แสดงแบบเดิม
const hasMeta = computed(() => schools.value.some(s => s.district || s.school_group))

function tally(list) { return { done: list.filter(s => s.done).length, total: list.length } }

const districts = computed(() => {
  const map = {}
  for (const s of schools.value) (map[s.district || 'ไม่ระบุ'] ||= []).push(s)
  return Object.keys(map).sort(thSort).map(d => ({ key: d, ...tally(map[d]) }))
})
const inDistrict = computed(() => schools.value.filter(s => !district.value || (s.district || 'ไม่ระบุ') === district.value))
const groups = computed(() => {
  const map = {}
  for (const s of inDistrict.value) (map[s.school_group || 'ไม่ระบุศูนย์'] ||= []).push(s)
  return Object.keys(map).sort(thSort).map(g => ({ key: g, ...tally(map[g]) }))
})

const filtered = computed(() => {
  const kw = q.value.trim()
  return inDistrict.value.filter(s =>
    (!group.value || (s.school_group || 'ไม่ระบุศูนย์') === group.value) &&
    (!kw || s.name.includes(kw)))
})
const sum = computed(() => tally(filtered.value))
const pct = computed(() => sum.value.total ? Math.round(sum.value.done / sum.value.total * 100) : 0)

// รายชื่อแยกตามศูนย์ (ค้นหา/กรองแล้ว) · ส่งแล้วขึ้นหลังยังไม่ส่ง เพื่อให้เห็นคนที่ต้องตามก่อน
const sections = computed(() => {
  const map = {}
  for (const s of filtered.value) {
    if (show.value === 'done' && !s.done) continue
    if (show.value === 'pending' && s.done) continue
    ;(map[s.school_group || 'ไม่ระบุศูนย์'] ||= []).push(s)
  }
  return Object.keys(map).sort(thSort).map(g => {
    const list = map[g].sort((a, b) => (a.done - b.done) || thSort(a.name, b.name))
    const all  = filtered.value.filter(s => (s.school_group || 'ไม่ระบุศูนย์') === g)
    return { key: g, list, ...tally(all) }
  })
})

function pickDistrict(d) { district.value = district.value === d ? '' : d; group.value = '' }
function pickGroup(g)    { group.value = group.value === g ? '' : g }
function chipClass(active) {
  return ['px-2.5 py-1 rounded-lg text-xs font-bold border transition-colors whitespace-nowrap',
    active ? 'bg-primary text-white border-primary' : 'bg-white/70 text-slate-600 border-slate-200 hover:border-primary/50']
}
</script>

<template>
  <div class="space-y-3">
    <!-- ภาพรวมตามตัวกรอง -->
    <div class="flex items-center gap-3">
      <div class="flex-1 h-2.5 rounded-full bg-slate-200 overflow-hidden">
        <div class="h-full bg-emerald-500 transition-all" :style="{ width: pct + '%' }"/>
      </div>
      <span class="text-xs font-bold text-slate-600 whitespace-nowrap">
        ส่งแล้ว {{ sum.done }}/{{ sum.total }} ({{ pct }}%)
      </span>
    </div>

    <template v-if="hasMeta">
      <!-- อำเภอ -->
      <div class="flex flex-wrap gap-1.5">
        <button type="button" :class="chipClass(!district)" @click="district = ''; group = ''">
          ทุกอำเภอ
        </button>
        <button v-for="d in districts" :key="d.key" type="button" :class="chipClass(district === d.key)" @click="pickDistrict(d.key)">
          อ.{{ d.key }} <span class="opacity-75 font-normal">{{ d.done }}/{{ d.total }}</span>
        </button>
      </div>
      <!-- ศูนย์ (ตามอำเภอที่เลือก) -->
      <div class="flex flex-wrap gap-1.5">
        <button type="button" :class="chipClass(!group)" @click="group = ''">ทุกศูนย์</button>
        <button v-for="g in groups" :key="g.key" type="button" :class="chipClass(group === g.key)" @click="pickGroup(g.key)">
          {{ g.key }}
          <span :class="['font-normal', group === g.key ? 'opacity-75' : (g.done === g.total ? 'text-emerald-600' : 'text-amber-600')]">
            {{ g.done }}/{{ g.total }}
          </span>
        </button>
      </div>
    </template>

    <!-- ค้นหา + แสดง -->
    <div class="flex flex-wrap items-center gap-2">
      <input v-model="q" type="search" placeholder="ค้นชื่อโรงเรียน..."
        class="flex-1 min-w-[10rem] px-3 py-1.5 text-sm border border-slate-200 rounded-xl bg-white/70 focus:outline-none focus:border-primary"/>
      <div class="flex gap-0.5 bg-slate-100 p-0.5 rounded-xl text-xs font-bold">
        <button v-for="o in [['all','ทั้งหมด'],['pending','ยังไม่ส่ง'],['done','ส่งแล้ว']]" :key="o[0]" type="button"
          @click="show = o[0]"
          :class="['px-2.5 py-1 rounded-lg', show === o[0] ? 'bg-white shadow-sm text-slate-800' : 'text-slate-500']">
          {{ o[1] }}
        </button>
      </div>
    </div>

    <!-- รายชื่อแยกตามศูนย์ -->
    <div class="max-h-96 overflow-y-auto space-y-3 pr-1">
      <div v-for="sec in sections" :key="sec.key">
        <p v-if="hasMeta" class="text-xs font-bold text-slate-500 mb-1.5 flex items-center gap-2">
          {{ sec.key }}
          <span :class="sec.done === sec.total ? 'text-emerald-600' : 'text-amber-600'">{{ sec.done }}/{{ sec.total }}</span>
        </p>
        <div class="flex flex-wrap gap-1.5">
          <span v-for="s in sec.list" :key="s.id"
            :class="['text-xs px-2 py-0.5 rounded-lg inline-flex items-center gap-1',
              s.done ? 'bg-emerald-100 text-emerald-700' : 'bg-amber-50 text-amber-700 border border-amber-200']">
            <span aria-hidden="true">{{ s.done ? '✓' : '•' }}</span>{{ s.name }}
          </span>
        </div>
      </div>
      <p v-if="!sections.length" class="text-xs text-slate-400 py-2">
        {{ show === 'pending' && sum.total ? 'ทุกโรงเรียนในตัวกรองนี้ดำเนินการแล้ว ✓' : 'ไม่พบโรงเรียน' }}
      </p>
    </div>
  </div>
</template>
