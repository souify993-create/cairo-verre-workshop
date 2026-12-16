"use client";
import { useState } from "react";
import type { ExpenseCategory, ExpenseRecord } from "@/lib/operations";
import type { PaymentMethod } from "@/lib/ledger";
const categories:ExpenseCategory[]=["Salaire","Avance","Loyer","Carburant","Transport","Autre"];
const methods:PaymentMethod[]=["Espèces","Virement","Chèque","Effet"];
const money=(n:number)=>new Intl.NumberFormat("fr-MA",{style:"currency",currency:"MAD",maximumFractionDigits:2}).format(n);
const today=()=>{const d=new Date();return [d.getFullYear(),String(d.getMonth()+1).padStart(2,"0"),String(d.getDate()).padStart(2,"0")].join("-");};
export function ExpensesPanel({expenses,onAdd}:{expenses:ExpenseRecord[];onAdd:(x:ExpenseRecord)=>void}){
 const [category,setCategory]=useState<ExpenseCategory>("Loyer"),[amount,setAmount]=useState(0),[method,setMethod]=useState<PaymentMethod>("Espèces");
 const submit=()=>{if(amount<=0)return;const date=today();onAdd({id:crypto.randomUUID(),name:category,category,amount,frequency:"Jour",paymentMethod:method,startDate:date});setAmount(0);};
 return <div className="content">
  <div className="intro"><div><h2>Dépenses</h2><p>سجّل المصروف والمبلغ، وسيظهر مرة واحدة في Sortie.</p></div><span className="draft-count">{expenses.length} opération(s)</span></div>
  <section className="panel"><div className="panel-heading"><div><h3>Nouvelle dépense</h3><p>Pas de répartition automatique ni de périodicité.</p></div></div>
   <div className="form-grid" style={{gridTemplateColumns:"repeat(2,minmax(0,1fr))",gap:12}}>
    <label className="field"><span>Type</span><select className="text-input" value={category} onChange={e=>setCategory(e.target.value as ExpenseCategory)}>{categories.map(x=><option key={x}>{x}</option>)}</select></label>
    <label className="field"><span>Montant (DH)</span><input className="text-input" type="number" min="0" step="0.01" value={amount||""} onChange={e=>setAmount(Number(e.target.value))}/></label>
    <label className="field"><span>Méthode de paiement</span><select className="text-input" value={method} onChange={e=>setMethod(e.target.value as PaymentMethod)}>{methods.map(x=><option key={x}>{x}</option>)}</select></label>
   </div>
   <button className="save-btn" onClick={submit} disabled={amount<=0}>Enregistrer la dépense</button>
  </section>
  <section className="panel"><div className="panel-heading"><div><h3>Historique des dépenses</h3><p>Chaque opération est conservée avec son montant réel.</p></div></div>
   {expenses.length?expenses.map(x=><div className="saved-draft" key={x.id}><div><strong>{x.category}</strong><span>{x.startDate} · {x.paymentMethod}</span></div><strong>{money(x.amount)}</strong></div>):<div className="empty-inline">Aucune dépense enregistrée.</div>}
  </section>
 </div>;
}
