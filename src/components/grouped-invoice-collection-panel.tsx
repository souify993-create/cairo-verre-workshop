"use client";
import { useMemo, useState } from "react";
import type { GroupedInvoicePaymentInput } from "@/components/caisse-payment-panel";

type Invoice={id:string;invoice_number:string;customer_name:string;invoice_date:string;total_ttc:number};
type ExistingPayment={id:string;invoiceId:string;invoiceNumber:string;customer:string;method:"Espèces"|"Virement"|"Chèque"|"Effet";amount:number;status:"pending"|"confirmed"|"cancelled"|"rejected";date:string;dueDate?:string;reference?:string};
type Method=GroupedInvoicePaymentInput["method"];
const money=(n:number)=>new Intl.NumberFormat("fr-MA",{style:"currency",currency:"MAD",maximumFractionDigits:2}).format(n);
const today=()=>{const d=new Date();return [d.getFullYear(),String(d.getMonth()+1).padStart(2,"0"),String(d.getDate()).padStart(2,"0")].join("-");};

export function GroupedInvoiceCollectionPanel({invoices,payments,onCollect}:{invoices:Invoice[];payments:ExistingPayment[];onCollect:(invoiceId:string,newPayments:GroupedInvoicePaymentInput[])=>Promise<boolean>}){
 const [invoiceId,setInvoiceId]=useState("");
 const [method1,setMethod1]=useState<Method>("Espèces"),[amount1,setAmount1]=useState(""),[date1,setDate1]=useState(today),[reference1,setReference1]=useState(""),[dueDate1,setDueDate1]=useState("");
 const [useSecond,setUseSecond]=useState(false),[method2,setMethod2]=useState<Method>("Virement"),[amount2,setAmount2]=useState(""),[date2,setDate2]=useState(today),[reference2,setReference2]=useState(""),[dueDate2,setDueDate2]=useState("");
 const [saving,setSaving]=useState(false);
 const dueInvoices=useMemo(()=>invoices.map(invoice=>{
  const active=payments.filter(payment=>payment.invoiceId===invoice.id&&payment.status!=="cancelled"&&payment.status!=="rejected");
  const paid=active.reduce((sum,payment)=>sum+payment.amount,0);
  return {...invoice,activeCount:active.length,remaining:Math.max(0,Math.round((Number(invoice.total_ttc)-paid)*100)/100)};
 }).filter(invoice=>invoice.remaining>0.009),[invoices,payments]);
 const selected=dueInvoices.find(invoice=>invoice.id===invoiceId)||dueInvoices[0];
 const slots:number=2;
 const total=selected?.remaining||0;
 const parsed1=Number(amount1),parsed2=Number(amount2);
 const valid1=amount1.trim()!==""&&Number.isFinite(parsed1)&&parsed1>0;
 const valid2=!useSecond||(amount2.trim()!==""&&Number.isFinite(parsed2)&&parsed2>0);
 const newTotal=(Math.round(parsed1*100)+(useSecond?Math.round(parsed2*100):0))/100;
 const exact=valid1&&valid2&&newTotal>0&&Math.round(newTotal*100)<=Math.round(total*100);
 const instrument1=method1==="Chèque"||method1==="Effet",instrument2=method2==="Chèque"||method2==="Effet";
 const instrumentsValid=(!instrument1||(reference1.trim()&&dueDate1))&&(!useSecond||!instrument2||(reference2.trim()&&dueDate2));
 const reset=()=>{setAmount1("");setAmount2("");setReference1("");setReference2("");setDueDate1("");setDueDate2("");setUseSecond(false);};
 return <section className="panel">
  <div className="panel-heading"><div><h3>Régulariser une facture existante</h3><p>Ajoutez un règlement total ou partiel à une facture existante, sans créer une nouvelle facture. Les chèques et effets en attente restent comptabilisés jusqu’à leur encaissement ou leur rejet.</p></div><span className="draft-count">{dueInvoices.length} facture(s)</span></div>
  {!dueInvoices.length?<div className="empty-inline">Aucune facture regroupée avec un reste à encaisser.</div>:<>
   <label className="field"><span>Facture à régulariser</span><select className="text-input" value={selected?.id||""} onChange={e=>{setInvoiceId(e.target.value);reset();}}>{dueInvoices.map(invoice=><option key={invoice.id} value={invoice.id}>{invoice.invoice_number} · {invoice.customer_name} · Reste {money(invoice.remaining)}</option>)}</select></label>
   {selected&&<><div className="summary-line" style={{marginTop:14}}><span>{selected.customer_name} · Total facture</span><strong>{money(Number(selected.total_ttc))}</strong></div><div className="summary-line"><span>Reste à encaisser</span><strong>{money(total)}</strong></div>
    {slots===0?<div className="empty-inline">Cette facture a déjà deux moyens de paiement actifs. Supprimez un instrument si nécessaire avant d’ajouter un autre.</div>:<>
     <div className="form-grid" style={{gridTemplateColumns:"repeat(auto-fit,minmax(190px,1fr))",gap:14,marginTop:14}}>
      <label className="field"><span>Moyen de paiement</span><select className="text-input" value={method1} onChange={e=>setMethod1(e.target.value as Method)}><option>Espèces</option><option>Virement</option><option>Chèque</option><option>Effet</option></select></label>
      <label className="field"><span>Montant (DH)</span><input className="text-input" type="number" min="0.01" step="0.01" value={amount1} onChange={e=>setAmount1(e.target.value)}/></label>
      <label className="field"><span>Date</span><input className="text-input" type="date" value={date1} onChange={e=>setDate1(e.target.value)}/></label>
      {instrument1&&<><label className="field"><span>Référence</span><input className="text-input" value={reference1} onChange={e=>setReference1(e.target.value)}/></label><label className="field"><span>Échéance</span><input className="text-input" type="date" value={dueDate1} onChange={e=>setDueDate1(e.target.value)}/></label></>}
     </div>
     {slots>=2&&<div className="payment-split-row"><button type="button" className="payment-split-toggle" aria-expanded={useSecond} onClick={()=>{setUseSecond(value=>!value);setAmount2("");setReference2("");setDueDate2("");}}><span className="payment-split-symbol">{useSecond?"−":"＋"}</span>{useSecond?"Retirer le deuxième moyen":"Ajouter un deuxième moyen"}</button></div>}
     {useSecond&&slots>=2&&<div className="form-grid" style={{gridTemplateColumns:"repeat(auto-fit,minmax(190px,1fr))",gap:14,marginTop:12}}>
      <label className="field"><span>Deuxième moyen</span><select className="text-input" value={method2} onChange={e=>setMethod2(e.target.value as Method)}><option>Espèces</option><option>Virement</option><option>Chèque</option><option>Effet</option></select></label>
      <label className="field"><span>Montant (DH)</span><input className="text-input" type="number" min="0.01" step="0.01" value={amount2} onChange={e=>setAmount2(e.target.value)}/></label>
      <label className="field"><span>Date</span><input className="text-input" type="date" value={date2} onChange={e=>setDate2(e.target.value)}/></label>
      {instrument2&&<><label className="field"><span>Référence</span><input className="text-input" value={reference2} onChange={e=>setReference2(e.target.value)}/></label><label className="field"><span>Échéance</span><input className="text-input" type="date" value={dueDate2} onChange={e=>setDueDate2(e.target.value)}/></label></>}
     </div>}
     <div className="summary-line" style={{marginTop:14}}><span>Total des nouveaux paiements</span><strong style={{color:exact?"#167b55":"#b84d45"}}>{money((Number.isFinite(parsed1)?parsed1:0)+(useSecond&&Number.isFinite(parsed2)?parsed2:0))}</strong></div>
     {!exact&&<p className="local-note">Le total des nouveaux paiements ne peut pas dépasser le reste dû.</p>}
     <div className="draft-actions" style={{marginTop:14}}><button className="add-btn" disabled={saving||!exact||!instrumentsValid||!date1||(useSecond&&!date2)} onClick={async()=>{
      if(!selected||saving||!exact||!instrumentsValid)return;
      const newPayments:GroupedInvoicePaymentInput[]=[{id:crypto.randomUUID(),method:method1,amount:Math.round(parsed1*100)/100,date:date1,...(instrument1?{reference:reference1.trim(),dueDate:dueDate1}:{})},...(useSecond?[{id:crypto.randomUUID(),method:method2,amount:Math.round(parsed2*100)/100,date:date2,...(instrument2?{reference:reference2.trim(),dueDate:dueDate2}:{})}]:[])];
      setSaving(true);try{if(await onCollect(selected.id,newPayments))reset();}finally{setSaving(false);}
     }}>{saving?"Enregistrement…":"Enregistrer le règlement"}</button></div>
    </>}
   </>}
  </>}
 </section>;
}
