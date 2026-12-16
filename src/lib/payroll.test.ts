import test from "node:test";
import assert from "node:assert/strict";
import { attendanceHours, derivePayrollCashMovements, derivePayrollMovements, summarizePayroll, type Employee, type PayrollWeek } from "./payroll";
const employee:Employee={id:"emp-1",name:"Ali",weeklySalary:600,weeklyHours:48,active:true};
const week:PayrollWeek={id:"w1",employeeId:"emp-1",weekStart:"2026-11-23",attendance:Array.from({length:6},(_,i)=>({date:"2026-11-"+String(23+i).padStart(2,"0"),hours:8,status:"present" as const})),advances:[],salaryPayments:[]};
test("weekly wage is calculated from weekly salary divided by normal weekly hours",()=>{
 const s=summarizePayroll(week,employee);
 assert.equal(s.hours,48);assert.equal(s.earned,600);assert.equal(s.remaining,600);
});
test("fewer worked hours are paid proportionally",()=>{
 const partial={...week,attendance:week.attendance.map((d,i)=>({...d,hours:i<4?8:0,status:i<4?"present" as const:"absent" as const}))};
 const s=summarizePayroll(partial,employee);
 assert.equal(s.hours,32);assert.equal(s.earned,400);
});
test("special orange day counts as one full normal workday",()=>{
 const special={date:"2026-11-25",hours:0,status:"special" as const};
 assert.equal(attendanceHours(special,employee),8);
 const s=summarizePayroll({...week,attendance:[special,...week.attendance.slice(1)]},employee);
 assert.equal(s.hours,48);assert.equal(s.earned,600);
});
test("absence does not count toward paid hours",()=>{
 const absent={date:"2026-11-25",hours:0,status:"absent" as const};
 assert.equal(attendanceHours(absent,employee),0);
});
test("legacy advances and salary payments do not alter the attendance-based calculation",()=>{
 const legacy={...week,advances:[{id:"a1",date:"2026-11-24",amount:150,method:"Espèces" as const}],salaryPayments:[{id:"p1",date:"2026-11-29",amount:100,method:"Espèces" as const}]};
 const s=summarizePayroll(legacy,employee);
 assert.equal(s.earned,600);assert.equal(s.remaining,600);assert.equal(s.advances,0);assert.equal(s.paid,0);
});
test("payroll calculations never create daily journal or cash movements",()=>{
 assert.deepEqual(derivePayrollMovements([week],[employee]),[]);
 assert.deepEqual(derivePayrollCashMovements([week],[employee]),[]);
});
