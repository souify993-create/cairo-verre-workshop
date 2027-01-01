"use client";
import { useMemo, useState } from "react";
type Balance={customer_id:string;customer_name_snapshot:string;amount:number;balance_date:string};
type Payment={id:string;customer_id:string;method:"Espèces"|"Virement"|"Chèque"|"Effet";amount:number;payment_date:string;status:"pending"|"confirmed"|"cancelled";reference?:string;due_date?:string};
const money=(n:number)=>new Intl.NumberFormat("fr-MA",{style:"currency",currency:"MAD",maximumFractionDigits:2}).format(n);
const today=()=>{const d=new Date();return [d.getFullYear(),String(d.getMonth()+1).padStart(2,"0"),String(d.getDate()).padStart(2,"0")].join("-");};
export function OpeningBalanceCaissePanel({balances,payments,onAdd}:{balances:Balance[];payments:Payment[];onAdd:(p:{customer_id:string;method:Payment["method"];amount:number;payment_date:string;status:"pending"|"confirmed";reference?:string;due_date?:string})=>Promise<boolean>}){
 const [query,setQuery]=useState("");const [customerId,setCustomerId]=useState("");const [method,setMethod]=useState<Payment["method"]>("Espèces");const [amount,setAmount]=useState("");const [date,setDate]=useState(today);const [reference,setReference]=useState("");const [dueDate,setDueDate]=useState("");const [saving,setSaving]=useState(false);
 const rows=useMemo(()=>balances.map(b=>{const ps=payments.filter(p=>p.customer_id===b.customer_id&&p.status!=="cancelled");const paid=ps.filter(p=>p.status==="confirmed").reduce((s,p)=>s+p.amount,0);const pending=ps.filter(p=>p.status==="pending").reduce((s,p)=>s+p.amount,0);return {...b,paid,pending,remaining:Math.max(0,b.amount-paid)};}).sort((a,b)=>b.remaining-a.remaining),[balances,payments]);
 const filtered=rows.filter(r=>r.customer_name_snapshot.toLocaleLowerCase("fr").includes(query.trim().toLocaleLowerCase("fr")));
 const selected=rows.find(r=>r.customer_id===customerId);const parsed=Number(amount);const instrument=method==="Chèque"||method==="Effet";
 const valid=!!selected&&Number.isFinite(parsed)&&parsed>0&&parsed<=selected.remaining+0.001&&!!date&&(!instrument||(!!reference.trim()&&!!dueDate));
 const submit=async()=>{if(!valid||!selected)return;setSaving(true);try{const ok=await onAdd({customer_id:selected.customer_id,method,amount:Math.round(parsed*100)/100,payment_date:date,status:instrument?"pending":"confirmed",...(reference.trim()?{reference:reference.trim()}:{}),...(instrument?{due_date:dueDate}:{})});if(ok){setAmount("");setReference("");setDueDate("");}}finally{setSaving(false);}};
 const total=rows.reduce((s,r)=>s+r.remaining,0);
 return <section className="panel" style={{padding:16}}>
  <div className="panel-heading"><div><h3>Règlement des soldes initiaux</h3><p>Encaissez ici les anciennes dettes sans créer de nouvelle facture ni de commande.</p></div><strong style={{fontSize:18,color:"#a64b43"}}>{money(total)}</strong></div>
  <div style={{display:"grid",gridTemplateColumns:"repeat(auto-fit,minmax(190px,1fr))",gap:10,marginBottom:12}}>
   <label className="field"><span>Rechercher un client</span><input className="text-input" value={query} onChange={e=>setQuery(e.target.value)} placeholder="Nom du client"/></label>
   <label className="field"><span>Client</span><select className="text-input" value={customerId} onChange={e=>setCustomerId(e.target.value)}><option value="">Choisir un client</option>{filtered.map(r=><option key={r.customer_id} value={r.customer_id}>{r.customer_name_snapshot} · {money(r.remaining)}</option>)}</select></label>
   <label className="field"><span>Moyen de paiement</span><select className="text-input" value={method} onChange={e=>setMethod(e.target.value as Payment["method"])}><option>Espèces</option><option>Virement</option><option>Chèque</option><option>Effet</option></select></label>
   <label className="field"><span>Montant (DH)</span><input className="text-input" type="number" min="0.01" step="0.01" value={amount} onChange={e=>setAmount(e.target.value)} placeholder="0.00"/></label>
   <label className="field"><span>Date du règlement</span><input className="text-input" type="date" value={date} onChange={e=>setDate(e.target.value)}/></label>
   {instrument&&<><label className="field"><span>Référence du chèque / effet</span><input className="text-input" value={reference} onChange={e=>setReference(e.target.value)} placeholder="N° de référence"/></label><label className="field"><span>Date d'échéance</span><input className="text-input" type="date" value={dueDate} onChange={e=>setDueDate(e.target.value)}/></label></>}
  </div>
  {selected&&<p className="local-note" style={{margin:"0 0 12px"}}>Solde initial : {money(selected.amount)} · Déjà encaissé : {money(selected.paid)} · Chèques / effets en attente : {money(selected.pending)} · Reste à régler : <strong>{money(selected.remaining)}</strong></p>}
  <button className="primary-btn" disabled={!valid||saving} onClick={()=>void submit()}>{saving?"Enregistrement…":"Enregistrer le règlement"}</button>
  <div style={{overflowX:"auto",marginTop:16}}><table style={{width:"100%",borderCollapse:"collapse",fontSize:12}}><thead><tr>{["Client","Solde initial","Encaissé","En attente","Reste"].map(x=><th key={x} style={{textAlign:x==="Client"?"left":"right",padding:9}}>{x}</th>)}</tr></thead><tbody>{rows.map(r=><tr key={r.customer_id} style={{borderTop:"1px solid #e7ecee"}}><td style={{padding:9}}>{r.customer_name_snapshot}</td><td style={{padding:9,textAlign:"right"}}>{money(r.amount)}</td><td style={{padding:9,textAlign:"right"}}>{money(r.paid)}</td><td style={{padding:9,textAlign:"right"}}>{money(r.pending)}</td><td style={{padding:9,textAlign:"right",fontWeight:700,color:r.remaining>0?"#a64b43":"#16845b"}}>{money(r.remaining)}</td></tr>)}</tbody></table></div>
 </section>;
}
