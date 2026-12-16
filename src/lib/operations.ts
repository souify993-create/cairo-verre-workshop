import type { PaymentMethod } from "./ledger";
export type ExpenseCategory = "Salaire" | "Avance" | "Loyer" | "Carburant" | "Transport" | "Autre" | "Eau" | "Électricité" | "Maintenance" | "Autres";
export type ExpenseFrequency = "Jour" | "Semaine" | "Mois" | "Année";
export type ExpenseRecord = {
 id:string; name:string; category:ExpenseCategory; amount:number; frequency:ExpenseFrequency;
 paymentMethod:PaymentMethod; startDate:string; endDate?:string;
};
export type OperationalMovement = {
 orderId:string; reference:string; method:PaymentMethod; direction:"Sortie"; amount:number;
 kind:"Dépense"; counterparty:string; date:string;
};
const validDate=(value:string)=>{
 if(!/^\d{4}-\d{2}-\d{2}$/.test(value))return false;
 const [year,month,day]=value.split("-").map(Number);
 const date=new Date(Date.UTC(year,month-1,day));
 return date.getUTCFullYear()===year&&date.getUTCMonth()===month-1&&date.getUTCDate()===day;
};
// Every expense is recorded once, for its full amount, on its entry date.
export function dailyExpenseAmount(expense:ExpenseRecord):number {
 return Number.isFinite(expense.amount)&&expense.amount>0?expense.amount:0;
}
export function deriveExpenseMovements(expenses:ExpenseRecord[],date:string):OperationalMovement[] {
 if(!validDate(date))return [];
 return expenses.filter(expense=>validDate(expense.startDate)&&expense.startDate===date&&dailyExpenseAmount(expense)>0)
 .map(expense=>({orderId:expense.id,reference:expense.name,method:expense.paymentMethod,direction:"Sortie",amount:dailyExpenseAmount(expense),kind:"Dépense",counterparty:expense.category,date:expense.startDate}));
}
