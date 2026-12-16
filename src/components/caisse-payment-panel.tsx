"use client";
import { useEffect, useMemo, useState } from "react";
import { createSupabaseBrowserClient } from "@/lib/supabase";
import type { StoredOrder } from "@/lib/workshop";
import { allocateGroupedInvoiceLines, type AllocatedInvoiceLine, type ExistingLineAllocation } from "@/lib/grouped-invoice-allocation";

type Method = "Espèces" | "Virement" | "Chèque" | "Effet";
export type GroupedInvoicePaymentInput = { id:string; method:Method; amount:number; date:string; reference?:string; dueDate?:string; status?:"pending"|"confirmed"|"cancelled"|"rejected" };
type InvoiceResult = { invoiceId:string; invoiceNumber:string; invoiceDate:string; totalTTC:number; customerICE?:string } | null;
type GroupedInvoiceHistoryRow = {id:string;invoice_number:string;customer_name:string;invoice_date:string;total_ttc:number;source_data?:any};
const money=(n:number)=>new Intl.NumberFormat("fr-MA",{style:"currency",currency:"MAD",maximumFractionDigits:2}).format(n);
const today=()=>{const d=new Date();return [d.getFullYear(),String(d.getMonth()+1).padStart(2,"0"),String(d.getDate()).padStart(2,"0")].join("-");};
const esc=(s:string)=>String(s??"").replace(/[&<>"']/g,ch=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[ch]||ch));

export function CaissePaymentPanel({orders,invoices=[],invoicePayments=[],groupedOrderPaid=[],onCreateGroupedInvoice,onInvoicedOrderIdsChange}:{orders:StoredOrder[];invoices?:GroupedInvoiceHistoryRow[];invoicePayments?:(GroupedInvoicePaymentInput&{invoiceId:string})[];groupedOrderPaid?:{orderId:string;amount:number}[];onCreateGroupedInvoice:(orders:StoredOrder[],allocations:AllocatedInvoiceLine[],payments:GroupedInvoicePaymentInput[])=>Promise<InvoiceResult>;onInvoicedOrderIdsChange?:(ids:string[])=>void}){
 const [invoiceLinksReady,setInvoiceLinksReady]=useState(false);
 const [invoiceLinksError,setInvoiceLinksError]=useState(false);
 const [invoicedOrderIds,setInvoicedOrderIds]=useState<string[]>([]);
 const [groupedTouchedOrderIds,setGroupedTouchedOrderIds]=useState<string[]>([]);
 const [existingLineAllocations,setExistingLineAllocations]=useState<ExistingLineAllocation[]>([]);
 const [lineIdsByOrder,setLineIdsByOrder]=useState<Record<string,{glass:string[];services:string[];accessories:string[]}>>({});
 const [loadedLineDataKey,setLoadedLineDataKey]=useState("");
 useEffect(()=>{let active=true;void (async()=>{try{const supabase=createSupabaseBrowserClient();const [links,touchedRows]=await Promise.all([supabase.rpc("cv_list_grouped_invoice_order_ids"),supabase.rpc("cv_list_grouped_invoice_order_ids_with_any")]);if(links.error)throw links.error;if(touchedRows.error)throw touchedRows.error;if(active){const first=Array.isArray(links.data)?links.data[0]:links.data;const ids=Array.isArray(first?.order_ids)?first.order_ids.map((id:string)=>String(id)):[];const touchedFirst=Array.isArray(touchedRows.data)?touchedRows.data[0]:touchedRows.data;const touched:string[]=Array.isArray(touchedFirst?.order_ids)?touchedFirst.order_ids.map((id:string)=>String(id)):[];setGroupedTouchedOrderIds(touched);setInvoicedOrderIds(ids);onInvoicedOrderIdsChange?.(touched);setInvoiceLinksReady(true);}}catch{if(active)setInvoiceLinksError(true);}})();return()=>{active=false;};},[onInvoicedOrderIdsChange]);
 const eligible=useMemo(()=>invoiceLinksReady?orders.filter(o=>o.status==="delivered"&&o.customer.trim()&&o.totalTTC>0&&!invoicedOrderIds.includes(o.id)):[],[orders,invoiceLinksReady,invoicedOrderIds]);
 const customers=useMemo(()=>[...new Set(orders.filter(o=>o.status==="delivered"&&o.customer.trim()&&!invoicedOrderIds.includes(o.id)&&Math.max(0,o.totalTTC-o.payments.filter(p=>p.status==="confirmed").reduce((sum,p)=>sum+p.amount,0)+o.refunds.filter(r=>r.status==="confirmed").reduce((sum,r)=>sum+r.amount,0))>0.009).map(o=>o.customer.trim()))].sort((a,b)=>a.localeCompare(b,"fr")),[orders,invoicedOrderIds]);
 const [customer,setCustomer]=useState("");
 const [customerQuery,setCustomerQuery]=useState("");
 const [customerPickerOpen,setCustomerPickerOpen]=useState(false);
 const [selectedIds,setSelectedIds]=useState<string[]>([]);
 const [method1,setMethod1]=useState<Method>("Espèces");
 const [amount1,setAmount1]=useState("");
 const [date1,setDate1]=useState(today);
 const [reference1,setReference1]=useState("");
 const [dueDate1,setDueDate1]=useState("");
 const [useSecond,setUseSecond]=useState(false);
 const [method2,setMethod2]=useState<Method>("Chèque");
 const [amount2,setAmount2]=useState("");
 const [date2,setDate2]=useState(today);
 const [reference2,setReference2]=useState("");
 const [dueDate2,setDueDate2]=useState("");
 const [saving,setSaving]=useState(false);
 const customerOrders=eligible.filter(o=>o.customer.trim().toLocaleLowerCase("fr")===customer.trim().toLocaleLowerCase("fr"));
 const groupedPaidByOrder=new Map<string,number>();for(const item of groupedOrderPaid){groupedPaidByOrder.set(item.orderId,(groupedPaidByOrder.get(item.orderId)||0)+item.amount);}const customerBalanceOrders=orders.filter(o=>o.status==="delivered"&&o.customer.trim().toLocaleLowerCase("fr")===customer.trim().toLocaleLowerCase("fr")).map(o=>({...o,confirmedPaid:o.payments.filter(p=>p.status==="confirmed").reduce((sum,p)=>sum+p.amount,0)+(groupedPaidByOrder.get(o.id)||0),confirmedRefunds:o.refunds.filter(r=>r.status==="confirmed").reduce((sum,r)=>sum+r.amount,0)})).map(o=>({...o,remaining:Math.max(0,o.totalTTC-o.confirmedPaid+o.confirmedRefunds)})).filter(o=>o.remaining>0.009);
 const customerBalanceTotal=customerBalanceOrders.reduce((sum,o)=>sum+o.remaining,0);
 const ordersWithHistory=customerBalanceOrders.filter(o=>o.payments.some(p=>p.status!=="cancelled")||o.refunds.length>0);
 const selectedOrders=customerOrders.filter(o=>selectedIds.includes(o.id)).sort((a,b)=>a.createdAt.localeCompare(b.createdAt));
 const selectedOrderIds=new Set(selectedOrders.map(order=>order.id));
 const selectedOrdersKey=selectedOrders.map(order=>order.id).join("|");
 useEffect(()=>{let active=true;if(!selectedOrdersKey){setExistingLineAllocations([]);setLineIdsByOrder({});setLoadedLineDataKey("");return()=>{active=false;};}setLoadedLineDataKey("");void (async()=>{try{const ids=selectedOrdersKey.split("|");const supabase=createSupabaseBrowserClient();const [allocations,lines]=await Promise.all([supabase.rpc("cv_list_grouped_invoice_line_allocations",{p_order_ids:ids}),supabase.rpc("cv_list_grouped_invoice_order_line_ids",{p_order_ids:ids})]);if(allocations.error)throw allocations.error;if(lines.error)throw lines.error;if(active){const existing:ExistingLineAllocation[]=(allocations.data||[]).map((row:any):ExistingLineAllocation=>({orderLineId:String(row.order_line_id),orderId:String(row.order_id),sourceQuantity:Number(row.source_quantity),amount:Number(row.amount_ttc)}));const grouped:Record<string,{glass:string[];services:string[];accessories:string[]}>= {};for(const row of lines.data||[]){const orderId=String(row.order_id),kind=String(row.line_type) as "glass"|"service"|"accessory";if(!grouped[orderId])grouped[orderId]={glass:[],services:[],accessories:[]};const key=kind==="glass"?"glass":kind==="service"?"services":"accessories";grouped[orderId][key].push(String(row.line_id));}setExistingLineAllocations(existing);setLineIdsByOrder(grouped);setLoadedLineDataKey(selectedOrdersKey);}}catch{if(active){setExistingLineAllocations([]);setLineIdsByOrder({});setInvoiceLinksError(true);}}})();return()=>{active=false;};},[selectedOrdersKey]);
 const lineDataReady=!selectedOrdersKey||loadedLineDataKey===selectedOrdersKey;
 const selectedExistingAllocations=existingLineAllocations.filter(item=>selectedOrderIds.has(item.orderId));
 const total=Math.max(0,Math.round((selectedOrders.reduce((sum,o)=>sum+Math.round(o.totalTTC*100)/100,0)-selectedExistingAllocations.reduce((sum,item)=>sum+item.amount,0))*100)/100);
 const parsed1=Number(amount1),parsed2=Number(amount2);
 const valid1=amount1.trim()!==""&&Number.isFinite(parsed1)&&parsed1>0;
 const valid2=!useSecond||(amount2.trim()!==""&&Number.isFinite(parsed2)&&parsed2>0);
 const paymentTotal=valid1&&valid2?(Math.round(parsed1*100)+(useSecond?Math.round(parsed2*100):0))/100:0;
 let allocationsPreview:AllocatedInvoiceLine[]=[];
 let allocationError="";
 if(lineDataReady&&paymentTotal>0&&selectedOrders.length){try{allocationsPreview=allocateGroupedInvoiceLines(selectedOrders.map(order=>({...order,lineIds:lineIdsByOrder[order.id]})),paymentTotal,selectedExistingAllocations);}catch(error){allocationError=error instanceof Error?error.message:"Répartition impossible.";}}
 const instrument1=method1==="Chèque"||method1==="Effet",instrument2=method2==="Chèque"||method2==="Effet";
 const instrumentValid=(!instrument1||(reference1.trim()&&dueDate1))&&(!useSecond||!instrument2||(reference2.trim()&&dueDate2));
 const resetSelection=(name:string)=>{setCustomer(name);setCustomerQuery(name);setCustomerPickerOpen(false);setSelectedIds([]);setAmount1("");setAmount2("");setReference1("");setReference2("");setDueDate1("");setDueDate2("");};
 const customerMatches=customers.filter(name=>name.toLocaleLowerCase("fr").normalize("NFD").replace(/[\u0300-\u036f]/g,"").includes(customerQuery.trim().toLocaleLowerCase("fr").normalize("NFD").replace(/[\u0300-\u036f]/g,"")));
 const toggleOrder=(id:string)=>{setSelectedIds(ids=>ids.includes(id)?ids.filter(x=>x!==id):[...ids,id]);setAmount1("");setAmount2("");};
 const printInvoice=(w:Window,result:NonNullable<InvoiceResult>,chosen:StoredOrder[],allocations:AllocatedInvoiceLine[]|null,payments:GroupedInvoicePaymentInput[])=>{
  const rawRows=allocations?allocations.map(line=>({label:line.label,detail:line.detail,qty:line.quantity,unit:line.unit,unitPrice:line.unitPrice,amount:line.amount})):chosen.flatMap(order=>[...order.lines.glass.map(line=>({label:line.label||"Vitrage",detail:(line.widthMm/1000).toFixed(2)+" × "+(line.heightMm/1000).toFixed(2)+" m",qty:Number(line.quantity),unit:"m²",unitPrice:Number(line.pricePerM2),amount:Number(line.quantity)*Number(line.pricePerM2)})),...order.lines.services.map(line=>({label:line.name,detail:"",qty:Number(line.quantity),unit:line.unit,unitPrice:Number(line.unitPrice),amount:Number(line.quantity)*Number(line.unitPrice)})),...order.lines.accessories.map(line=>({label:line.label,detail:"",qty:Number(line.quantity),unit:"unité",unitPrice:Number(line.unitPrice),amount:Number(line.quantity)*Number(line.unitPrice)}))]);
  const groupedRows=new Map<string,{label:string;detail:string;qty:number;unit:string;unitPrice:number;amount:number}>();
  for(const row of rawRows){const key=[row.label,row.detail,row.unit,row.unitPrice.toFixed(4)].join("|");const existing=groupedRows.get(key);if(existing){existing.qty+=row.qty;existing.amount+=row.amount;}else groupedRows.set(key,{...row});}
  const rows=[...groupedRows.values()];
  const quantity=(n:number,unit:string)=>new Intl.NumberFormat("fr-MA",{minimumFractionDigits:unit==="m²"?2:0,maximumFractionDigits:2}).format(n);
  const rowsHtml=rows.map(r=>"<tr><td>"+esc(r.label)+"</td><td>"+(r.detail?esc(r.detail):"—")+"</td><td class='num'>"+quantity(r.qty,r.unit)+" "+esc(r.unit)+"</td><td class='num'>"+money(r.unitPrice)+"</td><td class='num'>"+money(r.amount)+"</td></tr>").join("");
  const paymentHtml=payments.filter(p=>p.status!=="rejected"&&p.status!=="cancelled").map(p=>"<tr><td>"+esc(p.method)+"</td><td>"+esc(p.reference||"—")+"</td><td>"+esc(p.date)+(p.dueDate?" · Échéance "+esc(p.dueDate):"")+"</td><td class='num'>"+money(p.amount)+"</td></tr>").join("");
  w.document.write("<!doctype html><html lang='fr'><head><meta charset='utf-8'><title>Facture "+esc(result.invoiceNumber)+"</title><style>@page{size:A4;margin:14mm}*{box-sizing:border-box}body{font:12px Arial;color:#17324f}.head{display:flex;justify-content:space-between;border-bottom:3px solid #2563a6;padding-bottom:20px;margin-bottom:24px}.brand{font-size:23px;font-weight:800;color:#174b80}.client-block{margin:0 0 24px;padding:0;background:transparent;border:0;border-radius:0;text-align:right}.client-block strong{font-size:16px;color:#17324f}.muted{color:#66798c;font-size:11px}.title{text-align:right}.title h1{margin:0;color:#174b80;font-size:25px}h3{font-size:13px;color:#174b80;margin:22px 0 8px}table{width:100%;border-collapse:collapse;margin:8px 0 14px}th,td{padding:8px;border:1px solid #d8e2eb;text-align:left}th{background:#eef5fc;color:#174b80}.num{text-align:right}.total{text-align:right;font-size:20px;font-weight:800;margin:18px 0;color:#174b80}.foot{margin-top:30px;border-top:1px solid #d8e2eb;padding-top:12px;display:flex;justify-content:center;align-items:center;gap:12px;color:#66798c;font-size:10px}@media print{button{display:none}}</style></head><body><header class='head'><div><div class='brand'>CAIRO VERRE</div><div class='muted'>VITRERIE · MIROITERIE<br>72, Lotissement Al Wiam, Rdc - Mediouna</div></div><div class='title'><h1>FACTURE</h1><strong>"+esc(result.invoiceNumber)+"</strong><div>"+esc(result.invoiceDate)+"</div></div></header><div class='client-block'><strong>Client : "+esc(chosen[0]?.customer||"")+"</strong></div><h3>PRESTATIONS ET ARTICLES</h3><table><thead><tr><th>Désignation</th><th>Détail</th><th class='num'>Quantité</th><th class='num'>Prix unitaire</th><th class='num'>Total</th></tr></thead><tbody>"+rowsHtml+"</tbody></table><h3>RÈGLEMENT</h3><table><thead><tr><th>Moyen</th><th>Référence</th><th>Date</th><th class='num'>Montant</th></tr></thead><tbody>"+paymentHtml+"</tbody></table><div style='margin-top:18px;text-align:right;line-height:1.8'><div>Total HT : "+money(result.totalTTC/1.2)+"</div><div>TVA 20% : "+money(result.totalTTC-result.totalTTC/1.2)+"</div><div class='total'>TOTAL TTC : "+money(result.totalTTC)+"</div></div><div class='foot'><span>ICE : 002843449000049</span><span>RC : 507771</span></div></body></html>");
  w.document.close();
  window.setTimeout(()=>{try{if(!w.closed){w.focus();w.print();}}catch(error){console.error("Ouverture de l’impression impossible",error);}},700);
 };
 return <><section className="panel">
  <div className="panel-heading"><div><h3>Facturer et encaisser</h3><p>Sélectionnez les commandes du même client. Vous pouvez facturer une partie de leur valeur, au moment du règlement.</p></div></div>
  {!invoiceLinksReady?<div className="empty-inline">{invoiceLinksError?"La facturation regroupée n’est pas encore activée sur la base de données.":"Vérification des commandes déjà facturées…"}</div>:!eligible.length?<div className="empty-inline">Aucune commande livrée et non facturée n’est disponible.</div>:<>
   <div className="form-grid" style={{gridTemplateColumns:"repeat(auto-fit,minmax(220px,1fr))",gap:14}}>
    <label className="field" style={{position:"relative"}}><span>Client · {customers.length} client(s) avec commande admissible</span><input className="text-input" value={customerQuery} onFocus={()=>setCustomerPickerOpen(true)} onChange={e=>{setCustomerQuery(e.target.value);setCustomerPickerOpen(true);if(customer&&e.target.value!==customer){setCustomer("");setSelectedIds([]);}}} placeholder="Rechercher un client par son nom…" autoComplete="off"/>{customerPickerOpen&&<div className="customer-suggestions" style={{position:"absolute",zIndex:30,top:"100%",left:0,right:0,maxHeight:260,overflowY:"auto",background:"#fff",border:"1px solid #d8e2eb",borderRadius:10,boxShadow:"0 10px 28px rgba(20,45,70,.16)"}}>{customerMatches.length?customerMatches.map(name=><button type="button" key={name} style={{display:"block",width:"100%",textAlign:"left",padding:"11px 14px",border:0,borderBottom:"1px solid #edf1f5",background:"#fff",color:"#17324f"}} onClick={()=>resetSelection(name)}>{name}</button>):<div className="empty-inline">Aucun client trouvé.</div>}</div>}</label>
   </div>
   {customer&&customerBalanceOrders.length>0&&<div className="panel" style={{marginTop:14,background:"#f8fbff",border:"1px solid #dce8f3"}}>
    <div className="panel-heading"><div><h3>Solde restant du client</h3><p>{customerBalanceOrders.length} commande(s) livrée(s) avec un solde restant, facturées ou non.</p></div><strong style={{color:"#a64b43",fontSize:17}}>{money(customerBalanceTotal)}</strong></div>
    <div style={{overflowX:"auto"}}><table style={{width:"100%",borderCollapse:"collapse",fontSize:13}}><thead><tr><th>Commande</th><th>Date</th><th style={{textAlign:"right"}}>Total TTC</th><th style={{textAlign:"right"}}>Payé</th><th style={{textAlign:"right"}}>Reste</th></tr></thead><tbody>{customerBalanceOrders.map(o=><tr key={o.id} style={{borderTop:"1px solid #e7ecee"}}><td><strong>{o.number}</strong>{o.payments.some(p=>p.status!=="cancelled")&&<div className="local-note">Règlement historique</div>}</td><td>{o.createdAt.slice(0,10)}</td><td style={{textAlign:"right"}}>{money(o.totalTTC)}</td><td style={{textAlign:"right"}}>{money(o.confirmedPaid)}</td><td style={{textAlign:"right",fontWeight:700,color:"#a64b43"}}>{money(o.remaining)}</td></tr>)}</tbody></table></div>
    {ordersWithHistory.length>0&&<p className="local-note" style={{marginTop:10}}>Les chèques et effets en attente sont pris en compte dans le solde restant, sans être comptés comme encaissements confirmés dans le journal de caisse.</p>}
   </div>}
   {customer&&!customerOrders.length&&customerBalanceOrders.length===0&&<div className="empty-inline" style={{marginTop:12}}>Aucun solde restant à régler pour ce client.</div>}
   {customerOrders.length>0&&<div style={{marginTop:16}}>
    <div className="panel-heading"><div><h3>Commandes disponibles</h3><p>Cochez les commandes à réunir dans la même facture.</p></div><strong>{selectedIds.length} sélectionnée(s)</strong></div>
    <div style={{overflowX:"auto"}}><table style={{width:"100%",borderCollapse:"collapse",fontSize:13}}><thead><tr><th></th><th>Commande</th><th>Date</th><th style={{textAlign:"right"}}>Valeur non facturée</th></tr></thead><tbody>{customerOrders.map(o=>{const already=existingLineAllocations.filter(item=>item.orderId===o.id).reduce((sum,item)=>sum+item.amount,0);return <tr key={o.id} style={{borderTop:"1px solid #e7ecee"}}><td><input type="checkbox" checked={selectedIds.includes(o.id)} onChange={()=>toggleOrder(o.id)}/></td><td><strong>{o.number}</strong></td><td>{o.createdAt.slice(0,10)}</td><td style={{textAlign:"right"}}>{money(Math.max(0,o.totalTTC-already))}</td></tr>;})}</tbody></table></div>
   </div>}
   {selectedOrders.length>0&&<div style={{marginTop:18}}>
    <div className="summary-line"><span>Valeur encore disponible · {selectedOrders.length} commande(s)</span><strong>{money(total)}</strong></div>
    {allocationError&&<p className="local-note">{allocationError}</p>}
    {allocationsPreview.length>0&&<div style={{marginTop:12,overflowX:"auto"}}><table style={{width:"100%",borderCollapse:"collapse",fontSize:12}}><thead><tr><th>Commande</th><th>Désignation</th><th>Quantité facturée</th><th style={{textAlign:"right"}}>Montant</th></tr></thead><tbody>{allocationsPreview.map((line,index)=><tr key={line.orderLineId+":"+index}><td>{line.orderNumber}</td><td>{line.label}</td><td>{new Intl.NumberFormat("fr-MA",{maximumFractionDigits:6}).format(line.quantity)} {line.unit}</td><td style={{textAlign:"right"}}>{money(line.amount)}</td></tr>)}</tbody></table><div className="summary-line"><span>Total des lignes prévues</span><strong>{money(allocationsPreview.reduce((sum,line)=>sum+line.amount,0))}</strong></div></div>}
    <div className="form-grid" style={{gridTemplateColumns:"repeat(auto-fit,minmax(190px,1fr))",gap:14,marginTop:14}}>
     <label className="field"><span>Premier moyen de paiement</span><select className="text-input" value={method1} onChange={e=>setMethod1(e.target.value as Method)}><option>Espèces</option><option>Virement</option><option>Chèque</option><option>Effet</option></select></label>
     <label className="field"><span>Montant (DH)</span><input className="text-input" type="number" min="0.01" step="0.01" value={amount1} onChange={e=>setAmount1(e.target.value)} placeholder={money(total)}/></label>
     <label className="field"><span>Date</span><input className="text-input" type="date" value={date1} onChange={e=>setDate1(e.target.value)}/></label>
     {instrument1&&<><label className="field"><span>Référence du {method1}</span><input className="text-input" value={reference1} onChange={e=>setReference1(e.target.value)}/></label><label className="field"><span>Échéance</span><input className="text-input" type="date" value={dueDate1} onChange={e=>setDueDate1(e.target.value)}/></label></>}
    </div>
    <div className="payment-split-row"><button type="button" className="payment-split-toggle" aria-expanded={useSecond} onClick={()=>{setUseSecond(value=>!value);setAmount2("");setReference2("");setDueDate2("");}}><span className="payment-split-symbol">{useSecond?"−":"＋"}</span>{useSecond?"Retirer le deuxième moyen":"Ajouter un deuxième moyen"}</button></div>
    {useSecond&&<div className="form-grid" style={{gridTemplateColumns:"repeat(auto-fit,minmax(190px,1fr))",gap:14,marginTop:12}}>
     <label className="field"><span>Deuxième moyen</span><select className="text-input" value={method2} onChange={e=>setMethod2(e.target.value as Method)}><option>Espèces</option><option>Virement</option><option>Chèque</option><option>Effet</option></select></label>
     <label className="field"><span>Montant (DH)</span><input className="text-input" type="number" min="0.01" step="0.01" value={amount2} onChange={e=>setAmount2(e.target.value)}/></label>
     <label className="field"><span>Date</span><input className="text-input" type="date" value={date2} onChange={e=>setDate2(e.target.value)}/></label>
     {instrument2&&<><label className="field"><span>Référence du {method2}</span><input className="text-input" value={reference2} onChange={e=>setReference2(e.target.value)}/></label><label className="field"><span>Échéance</span><input className="text-input" type="date" value={dueDate2} onChange={e=>setDueDate2(e.target.value)}/></label></>}
    </div>}
    <div className="summary-line" style={{marginTop:16}}><span>Montant de la facture générée</span><strong style={{color:allocationsPreview.length?"#167b55":"#b84d45"}}>{money(paymentTotal)}</strong></div>
    {allocationError&&<p className="local-note">{allocationError}</p>}
    {!paymentTotal&&<p className="local-note">Saisissez le montant payé : la facture sera générée automatiquement pour ce même montant.</p>}
    <div className="draft-actions" style={{marginTop:16}}><button className="add-btn" disabled={saving||!lineDataReady||!selectedOrders.length||!allocationsPreview.length||!valid1||!valid2||!instrumentValid||!date1||(useSecond&&!date2)} onClick={async()=>{
      if(saving||!lineDataReady||!valid1||!valid2||!allocationsPreview.length||!instrumentValid)return;
      const payments:GroupedInvoicePaymentInput[]=[{id:crypto.randomUUID(),method:method1,amount:Math.round(parsed1*100)/100,date:date1,...(instrument1?{reference:reference1.trim(),dueDate:dueDate1}:{})},...(useSecond?[{id:crypto.randomUUID(),method:method2,amount:Math.round(parsed2*100)/100,date:date2,...(instrument2?{reference:reference2.trim(),dueDate:dueDate2}:{})}]:[])];
      const printWindow=window.open("","_blank","width=900,height=750");
      if(!printWindow){alert("Autorisez les fenêtres contextuelles pour imprimer la facture.");return;}
      setSaving(true);
      try{
       const result=await onCreateGroupedInvoice(selectedOrders,allocationsPreview,payments);
       if(result){onInvoicedOrderIdsChange?.([...new Set([...groupedTouchedOrderIds,...allocationsPreview.map(line=>line.orderId)])]);printInvoice(printWindow,result,selectedOrders,allocationsPreview,payments);setSelectedIds([]);setAmount1("");setAmount2("");setReference1("");setReference2("");setDueDate1("");setDueDate2("");}
       else printWindow.close();
      }catch(error){printWindow.close();throw error;}
      finally{setSaving(false);}
    }}>{saving?"Création de la facture…":"Créer la facture et encaisser"}</button></div>
   </div>}
  </>}
 </section>
 <section className="panel" style={{order:99}}>
  <div className="panel-heading"><div><h3>Historique des factures</h3><p>Les factures créées restent enregistrées ici. Vous pouvez les consulter et les réimprimer à tout moment.</p></div><span className="draft-count">{invoices.length} facture(s)</span></div>
  {invoices.length===0?<div className="empty-inline">Aucune facture regroupée enregistrée pour le moment.</div>:<div style={{overflowX:"auto"}}><table className="grouped-invoice-history-table" style={{width:"100%",borderCollapse:"separate",borderSpacing:"0 7px",fontSize:13,minWidth:700}}><thead><tr><th>Facture</th><th>Client</th><th>Date</th><th style={{textAlign:"right"}}>Total TTC</th><th></th></tr></thead><tbody>{[...invoices].sort((a,b)=>b.invoice_date.localeCompare(a.invoice_date)||b.invoice_number.localeCompare(a.invoice_number)).map(invoice=><tr key={invoice.id} style={{borderTop:"1px solid #e7ecee"}}><td style={{padding:"12px 10px",background:"#f8fafc",borderTop:"1px solid #e7ecee",borderBottom:"1px solid #e7ecee"}}><strong>{invoice.invoice_number}</strong></td><td style={{padding:"12px 10px",background:"#f8fafc",borderTop:"1px solid #e7ecee",borderBottom:"1px solid #e7ecee"}}>{invoice.customer_name}</td><td style={{padding:"12px 10px",background:"#f8fafc",borderTop:"1px solid #e7ecee",borderBottom:"1px solid #e7ecee"}}>{invoice.invoice_date}</td><td style={{textAlign:"right",padding:"12px 14px",whiteSpace:"nowrap",background:"#f8fafc",borderTop:"1px solid #e7ecee",borderBottom:"1px solid #e7ecee"}}>{money(Number(invoice.total_ttc))}</td><td style={{textAlign:"right",padding:"10px 12px",minWidth:190,background:"#f8fafc",borderTop:"1px solid #e7ecee",borderBottom:"1px solid #e7ecee"}}><button type="button" className="add-btn" style={{margin:0,whiteSpace:"nowrap"}} onClick={()=>{const source=invoice.source_data||{};const chosen=(Array.isArray(source.orders)?source.orders:[]) as StoredOrder[];const payments=invoicePayments.filter(payment=>payment.id&&payment.invoiceId===invoice.id);if(!chosen.length){alert("Les détails enregistrés de cette facture sont indisponibles.");return;}const savedAllocations=Array.isArray(source.allocations)?source.allocations as AllocatedInvoiceLine[]:null;const w=window.open("","_blank","width=900,height=750");if(!w){alert("Autorisez les fenêtres contextuelles pour imprimer la facture.");return;}printInvoice(w,{invoiceId:invoice.id,invoiceNumber:invoice.invoice_number,invoiceDate:invoice.invoice_date,totalTTC:Number(invoice.total_ttc),customerICE:source.customer?.ice},chosen,savedAllocations,payments);}}>Consulter / Imprimer</button></td></tr>)}</tbody></table></div>}
 </section></>;
}
