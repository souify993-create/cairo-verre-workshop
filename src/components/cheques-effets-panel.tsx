"use client";
import { useMemo, useState } from "react";
import type { StoredOrder } from "@/lib/workshop";
import type { SupplierInvoice } from "@/lib/workshop-storage";

type Kind = "Chèque" | "Effet";
type GroupedCustomerPaymentRow = {id:string;invoiceId:string;invoiceNumber:string;customer:string;method:string;reference?:string;amount:number;date:string;dueDate?:string;status:"pending"|"confirmed"|"cancelled"|"rejected"};
type Filter = "Tous" | "Clients" | "Fournisseurs" | "Archive";
const money=(n:number)=>new Intl.NumberFormat("fr-MA",{style:"currency",currency:"MAD",maximumFractionDigits:2}).format(n);
const dateLabel=(d?:string)=>d?new Date(d+"T12:00:00").toLocaleDateString("fr-FR"):"—";

export function ChequesEffetsPanel({orders,invoices,onUpdateOrder,onUpdateInvoice,groupedCustomerPayments=[],onUpdateGroupedCustomerPayment}:{orders:StoredOrder[];invoices:SupplierInvoice[];onUpdateOrder:(order:StoredOrder)=>Promise<boolean>;onUpdateInvoice:(invoice:SupplierInvoice)=>Promise<boolean>;groupedCustomerPayments?:GroupedCustomerPaymentRow[];onUpdateGroupedCustomerPayment?:(paymentId:string,action:"confirmed"|"rejected"|"delete")=>Promise<boolean>}){
 const [filter,setFilter]=useState<Filter>("Tous");
 const [kind,setKind]=useState<"Tous"|Kind>("Tous");
 const [status,setStatus]=useState<"Tous"|"En attente"|"Réglé"|"Rejeté"|"Supprimé">("Tous");
 const rows=useMemo(()=>{
  const customerRows=orders.flatMap(order=>order.payments.filter(p=>p.method==="Chèque"||p.method==="Effet").map(p=>({id:p.id,ownerId:order.id,owner:order.customer,document:order.number,kind:p.method as Kind,reference:p.reference||"—",amount:p.amount,registered:p.date,due:p.dueDate||p.date,state:p.status==="confirmed"?"Réglé":p.status==="cancelled"?"Supprimé":"En attente",side:"Clients" as const,source:"order" as const})));
  const supplierRows=invoices.flatMap(invoice=>(invoice.payments||[]).filter(p=>p.method==="Chèque"||p.method==="Effet").map(p=>({id:p.id,ownerId:invoice.id,owner:invoice.supplier,document:invoice.invoiceNumber,kind:p.method as Kind,reference:p.reference||invoice.chequeNumber||"—",amount:p.amount,registered:p.date,due:p.dueDate||invoice.chequeDate||p.date,state:p.status==="confirmed"?"Réglé":p.status==="cancelled"?"Supprimé":"En attente",side:"Fournisseurs" as const,source:"supplier" as const})));
  const groupedRows=groupedCustomerPayments.filter(p=>p.method==="Chèque"||p.method==="Effet").map(p=>({id:p.id,ownerId:p.invoiceId,owner:p.customer,document:p.invoiceNumber,kind:p.method as Kind,reference:p.reference||"—",amount:p.amount,registered:p.date,due:p.dueDate||p.date,state:p.status==="confirmed"?"Réglé":p.status==="cancelled"?"Supprimé":p.status==="rejected"?"Rejeté":"En attente",side:"Clients" as const,source:"grouped" as const}));
  return [...customerRows,...supplierRows,...groupedRows];
 },[orders,invoices,groupedCustomerPayments]);
 const [confirmRow,setConfirmRow]=useState<(typeof rows)[number]|null>(null);
 const [confirmAction,setConfirmAction]=useState<"delete"|"reject">("delete");
 const visible=rows.filter(r=>(filter==="Archive"?r.state!=="En attente":filter==="Tous"?true:r.side===filter&&(r.state==="En attente"||r.state==="Rejeté"))&&(kind==="Tous"||r.kind===kind)&&(status==="Tous"||r.state===status));
 const settle=async(row:typeof rows[number])=>{
  if(row.source==="grouped"){await onUpdateGroupedCustomerPayment?.(row.id,"confirmed");return;}
  if(row.side==="Clients"){const order=orders.find(o=>o.id===row.ownerId);if(!order)return;const updated={...order,payments:order.payments.map(p=>p.id===row.id?{...p,status:"confirmed" as const}:p),updatedAt:new Date().toISOString()};await onUpdateOrder(updated);}
  else {const invoice=invoices.find(x=>x.id===row.ownerId);if(!invoice)return;await onUpdateInvoice({...invoice,payments:(invoice.payments||[]).map(p=>p.id===row.id?{...p,status:"confirmed" as const}:p)});}
 };
 const reject=async(row:typeof rows[number])=>{setConfirmAction("reject");setConfirmRow(row);};
 const remove=async(row:typeof rows[number])=>{setConfirmAction("delete");setConfirmRow(row);};
 const confirmRemove=async()=>{
  const row=confirmRow;if(!row)return;setConfirmRow(null);
  if(confirmAction==="reject"){if(row.source==="grouped")await onUpdateGroupedCustomerPayment?.(row.id,"rejected");return;}
  if(row.source==="grouped"){await onUpdateGroupedCustomerPayment?.(row.id,"delete");return;}
  if(row.side==="Clients"){const order=orders.find(o=>o.id===row.ownerId);if(!order)return;await onUpdateOrder({...order,payments:order.payments.filter(p=>p.id!==row.id),updatedAt:new Date().toISOString()});}
  else {const invoice=invoices.find(x=>x.id===row.ownerId);if(!invoice)return;await onUpdateInvoice({...invoice,payments:(invoice.payments||[]).filter(p=>p.id!==row.id)});}
 };
 const total=visible.reduce((s,r)=>s+r.amount,0);
 return <div className="content">
  <div className="intro"><div><h2>Chèques & effets</h2><p>Suivi des règlements clients et fournisseurs, échéances et archive.</p></div><span className="draft-count">{rows.length} opération(s)</span></div>
  <section className="panel print-hide"><div className="panel-heading"><div><h3>Préparer la liste à imprimer</h3><p>Filtrez les opérations puis imprimez la liste affichée.</p></div></div>
   <div className="form-grid" style={{gridTemplateColumns:"repeat(auto-fit,minmax(160px,1fr))",gap:12}}>
    <label className="field"><span>Partie</span><select className="text-input" value={filter} onChange={e=>setFilter(e.target.value as Filter)}><option>Tous</option><option>Clients</option><option>Fournisseurs</option><option>Archive</option></select></label>
    <label className="field"><span>Type</span><select className="text-input" value={kind} onChange={e=>setKind(e.target.value as typeof kind)}><option>Tous</option><option>Chèque</option><option>Effet</option></select></label>
    <label className="field"><span>Statut</span><select className="text-input" value={status} onChange={e=>setStatus(e.target.value as typeof status)}><option>Tous</option><option>En attente</option><option>Réglé</option><option>Rejeté</option><option>Supprimé</option></select></label>
   </div>
   <div className="draft-actions" style={{justifyContent:"space-between",marginTop:12}}><strong>{visible.length} ligne(s) · {money(total)}</strong><button className="add-btn" onClick={()=>window.print()}>Imprimer la liste</button></div>
  </section>
  <section className="panel">
   <div className="panel-heading"><div><h3>{filter==="Archive"?"Archive chèques & effets":filter==="Tous"?"Clients & fournisseurs":filter+" — à régulariser"}</h3><p>Un instrument supprimé définitivement disparaît de la liste et son montant revient au solde dû.</p></div></div>
   {visible.length?<div style={{overflowX:"auto"}}><table style={{width:"100%",borderCollapse:"collapse",fontSize:13,minWidth:760}}><thead><tr>{["Nom","Type","Référence","Montant","Document lié","Date enregistrée","Échéance","Statut",""].map(h=><th key={h} style={{textAlign:"left",padding:9,borderBottom:"1px solid #dce4e8"}}>{h}</th>)}</tr></thead><tbody>{visible.map(row=><tr key={row.side+row.ownerId+row.id} style={{background:row.state==="Réglé"?"#e8f6ec":row.state==="Supprimé"?"#f1f3f5":row.state==="Rejeté"?"#fff1f0":undefined}}><td style={{padding:9,borderBottom:"1px solid #e8edef"}}>{row.owner}<small style={{display:"block",color:"#687985"}}>{row.side}</small></td><td>{row.kind}</td><td><strong>{row.reference}</strong></td><td>{money(row.amount)}</td><td>{row.document}</td><td>{dateLabel(row.registered)}</td><td>{dateLabel(row.due)}</td><td><strong>{row.state}</strong></td><td className="print-hide" style={{whiteSpace:"nowrap"}}>{row.state==="En attente"&&<button className="icon-btn" title="Régler" onClick={()=>settle(row)}>✓</button>}{row.state==="En attente"&&row.source==="grouped"&&<button className="icon-btn danger" title="Marquer comme rejeté" onClick={()=>reject(row)}>!</button>}{row.state!=="Supprimé"&&<button className="icon-btn danger" title="Supprimer définitivement" onClick={()=>remove(row)}>×</button>}</td></tr>)}</tbody></table></div>:<div className="empty-inline">Aucune opération ne correspond aux filtres.</div>}
   <div className="summary-line" style={{marginTop:16}}><span>{visible.length} opération(s)</span><strong>{money(total)}</strong></div>
  </section>
  {confirmRow&&<div role="presentation" onClick={()=>setConfirmRow(null)} style={{position:"fixed",inset:0,zIndex:1000,background:"rgba(15,30,48,.48)",display:"grid",placeItems:"center",padding:20}}><section role="dialog" aria-modal="true" style={{width:"min(100%,420px)",background:"#fff",borderRadius:18,padding:24,boxShadow:"0 24px 80px rgba(10,25,45,.24)"}} onClick={e=>e.stopPropagation()}><div style={{width:42,height:42,borderRadius:13,display:"grid",placeItems:"center",background:"#fff0ee",color:"#b9433b",fontSize:20,fontWeight:800,marginBottom:14}}>!</div><h3 style={{margin:"0 0 8px",fontSize:18,color:"#17324f"}}>{confirmAction==="reject"?"Marquer le "+confirmRow.kind+" comme rejeté ?":"Supprimer le "+confirmRow.kind+" ?"}</h3><p style={{margin:"0 0 22px",fontSize:14,lineHeight:1.65,color:"#607286"}}>{confirmAction==="reject"?"Le chèque ou l’effet restera dans l’historique avec le statut Rejeté. Son montant sera libéré et reviendra au reste dû.":confirmRow.source==="grouped"?"La facture regroupée entière sera supprimée, y compris les autres moyens de paiement (espèces ou virement). Toutes les commandes concernées redeviendront disponibles dans La caisse et le client devra être facturé de nouveau.":"Le moyen de paiement sera supprimé définitivement. Son montant reviendra au reste dû du client ou du fournisseur."}</p><div style={{display:"flex",justifyContent:"flex-end",gap:10}}><button className="add-btn" onClick={()=>setConfirmRow(null)}>Annuler</button><button className="add-btn" style={{background:"#b9433b",color:"#fff",borderColor:"#b9433b"}} onClick={confirmRemove}>{confirmAction==="reject"?"Marquer rejeté":confirmRow.source==="grouped"?"Supprimer la facture":"Supprimer"}</button></div></section></div>}
 </div>;
}
