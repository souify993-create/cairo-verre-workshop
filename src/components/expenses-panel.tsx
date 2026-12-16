"use client";
import { useState } from "react";
import type { ExpenseCategory, ExpenseRecord } from "@/lib/operations";
const categories:ExpenseCategory[]=["Salaire","Avance","Loyer","Carburant","Transport","Autre"];
const money=(n:number)=>new Intl.NumberFormat("fr-MA",{style:"currency",currency:"MAD",maximumFractionDigits:2}).format(n);
const today=()=>{const d=new Date();return [d.getFullYear(),String(d.getMonth()+1).padStart(2,"0"),String(d.getDate()).padStart(2,"0")].join("-");};
export function ExpensesPanel({expenses,onAdd,onDelete,onConfirmDelete}:{expenses:ExpenseRecord[];onAdd:(x:ExpenseRecord)=>Promise<boolean>;onDelete:(id:string)=>Promise<boolean>;onConfirmDelete:(message:string,title:string,confirmLabel:string,danger:boolean)=>Promise<boolean>}){
 const [category,setCategory]=useState<ExpenseCategory>("Loyer"),[customName,setCustomName]=useState(""),[amount,setAmount]=useState(0),[saving,setSaving]=useState(false);
 const submit=async()=>{if(amount<=0||saving||(category==="Autre"&&!customName.trim()))return;const date=today();setSaving(true);try{const saved=await onAdd({id:crypto.randomUUID(),name:category==="Autre"?customName.trim():category,category,amount,frequency:"Jour",paymentMethod:"Espèces",startDate:date});if(saved){setAmount(0);setCustomName("");}}finally{setSaving(false);}};
 return <div className="content">
  <div className="intro"><div><h2>Dépenses</h2><p>Enregistrez un montant ; il apparaîtra une seule fois dans Sortie.</p></div><span className="draft-count">{expenses.length} opération(s)</span></div>
  <section className="panel"><div className="panel-heading"><div><h3>Nouvelle dépense</h3><p>Pas de répartition automatique ni de périodicité.</p></div></div>
   <div className="form-grid" style={{gridTemplateColumns:"repeat(2,minmax(0,1fr))",gap:12}}>
    <label className="field"><span>Type</span><select className="text-input" value={category} onChange={e=>setCategory(e.target.value as ExpenseCategory)}>{categories.map(x=><option key={x}>{x}</option>)}</select></label>
    {category==="Autre"&&<label className="field"><span>Nom de la dépense</span><input className="text-input" type="text" value={customName} onChange={e=>setCustomName(e.target.value)} placeholder="Ex. Réparation, nettoyage…"/></label>}
    <label className="field"><span>Montant (DH)</span><input className="text-input" type="number" min="0" step="0.01" value={amount||""} onChange={e=>setAmount(Number(e.target.value))}/></label>
   </div>
   <button className="save-btn" onClick={submit} disabled={amount<=0||saving||(category==="Autre"&&!customName.trim())}>{saving?"Enregistrement…":"Enregistrer la dépense"}</button>
  </section>
  <section className="panel"><div className="panel-heading"><div><h3>Historique des dépenses</h3><p>Chaque opération est conservée avec son montant réel.</p></div></div>
   {expenses.length?expenses.map(x=><div className="saved-draft" key={x.id}><div><strong>{x.name||x.category}</strong><span>{x.startDate}</span></div><div className="draft-actions"><strong>{money(x.amount)}</strong><button type="button" className="add-btn" onClick={async()=>{const confirmed=await onConfirmDelete(`Voulez-vous vraiment supprimer la dépense « ${x.name||x.category} » de ${money(x.amount)} ? Cette action est définitive.`,`Supprimer cette dépense`,"Supprimer",true);if(confirmed)await onDelete(x.id);}}>Supprimer</button></div></div>):<div className="empty-inline">Aucune dépense enregistrée.</div>}
  </section>
 </div>;
}
