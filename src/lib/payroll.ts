import type { PaymentMethod } from "./ledger";
export type Employee = { id:string; name:string; phone?:string; weeklySalary:number; weeklyHours?:number; active:boolean };
export type AttendanceStatus = "present" | "absent" | "special";
export type AttendanceDay = { date:string; hours:number; status?:AttendanceStatus };
export type PayrollAdvance = { id:string; date:string; amount:number; method:PaymentMethod };
export type SalaryPayment = { id:string; date:string; amount:number; method:PaymentMethod };
export type PayrollWeek = { id:string; employeeId:string; weekStart:string; attendance:AttendanceDay[]; advances:PayrollAdvance[]; salaryPayments:SalaryPayment[] };
export type PayrollSummary = { earned:number; hours:number; advances:number; priorAdvanceDebt:number; payable:number; paid:number; remaining:number; advanceDebt:number };
const nonnegative=(n:number)=>Number.isFinite(n)?Math.max(0,n):0;
export function attendanceHours(day:AttendanceDay,employee:Employee):number {
 if(day.status==="absent")return 0;
 if(day.status==="special")return nonnegative(employee.weeklyHours||0)/6;
 return nonnegative(day.hours);
}
export function summarizePayroll(week:PayrollWeek,employee:Employee,_previousWeeks:PayrollWeek[]=[]):PayrollSummary{
 const weeklyHours=nonnegative(employee.weeklyHours||0);
 const hourlyRate=weeklyHours>0?nonnegative(employee.weeklySalary)/weeklyHours:0;
 const hours=week.attendance.reduce((s,d)=>s+attendanceHours(d,employee),0);
 const earned=hourlyRate*hours;
 return {earned,hours,advances:0,priorAdvanceDebt:0,payable:earned,paid:0,remaining:earned,advanceDebt:0};
}
export function addSalaryPayment(week:PayrollWeek,employee:Employee,previousWeeks:PayrollWeek[],payment:SalaryPayment):PayrollWeek{
 if(!Number.isFinite(payment.amount)||payment.amount<=0)throw new Error("Le montant du salaire versé doit être supérieur à zéro.");
 const summary=summarizePayroll(week,employee,previousWeeks);
 if(summary.paid+payment.amount>summary.payable+0.001)throw new Error("Le paiement dépasse le salaire restant après déduction des avances.");
 if(week.salaryPayments.some(p=>p.id===payment.id))throw new Error("Identifiant de paiement déjà utilisé.");
 return {...week,salaryPayments:[...week.salaryPayments,payment]};
}
// Payroll is a Personnel calculation only; it must never create automatic cash movements.
export type PayrollCashMovement={orderId:string;reference:string;method:PaymentMethod;direction:"Sortie";amount:number;kind:"Avance salaire"|"Salaire";counterparty:string;date:string};
export function derivePayrollMovements(_weeks:PayrollWeek[],_employees:Employee[]):PayrollCashMovement[]{return [];}
export type PayrollCashOutflow={orderId:string;reference:string;method:PaymentMethod;direction:"Sortie";amount:number;kind:"Avance salaire"|"Règlement salaire";counterparty:string;date:string};
export function derivePayrollCashMovements(_weeks:PayrollWeek[],_employees:Employee[]):PayrollCashOutflow[]{return [];}
