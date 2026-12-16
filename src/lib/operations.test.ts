import test from "node:test";
import assert from "node:assert/strict";
import { dailyExpenseAmount, deriveExpenseMovements, type ExpenseRecord } from "./operations";
const expense=(overrides:Partial<ExpenseRecord>={}):ExpenseRecord=>({
 id:"e1",name:"Loyer atelier",category:"Loyer",amount:3000,frequency:"Mois",paymentMethod:"Espèces",startDate:"2026-11-01",...overrides
});
test("expense amount is kept whole and never divided by a period",()=>{
 assert.equal(dailyExpenseAmount(expense({frequency:"Semaine",amount:600})),600);
 assert.equal(dailyExpenseAmount(expense({frequency:"Mois",amount:3000})),3000);
 assert.equal(dailyExpenseAmount(expense({frequency:"Année",amount:3650})),3650);
});
test("expense appears once on its recorded date only",()=>{
 const row=expense({endDate:"2026-11-30"});
 assert.equal(deriveExpenseMovements([row],"2026-10-31").length,0);
 assert.equal(deriveExpenseMovements([row],"2026-11-01")[0].amount,3000);
 assert.equal(deriveExpenseMovements([row],"2026-11-25").length,0);
 assert.equal(deriveExpenseMovements([row],"2026-12-01").length,0);
});
test("one-time expense keeps payment method and appears as a Sortie",()=>{
 const [movement]=deriveExpenseMovements([expense({amount:600,paymentMethod:"Virement"})],"2026-11-01");
 assert.equal(movement.direction,"Sortie");
 assert.equal(movement.method,"Virement");
 assert.equal(movement.amount,600);
 assert.equal(movement.kind,"Dépense");
});
test("invalid calendar dates are rejected instead of being normalized",()=>{
 assert.deepEqual(deriveExpenseMovements([expense()],"2026-02-31"),[]);
 assert.deepEqual(deriveExpenseMovements([expense({startDate:"2026-02-31"})],"2026-03-01"),[]);
});
