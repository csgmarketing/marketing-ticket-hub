import React, {useEffect, useState} from "react";

export default function PastTicketSearch({client, ticketKey}) {
  const [terms,setTerms]=useState("");
  const [request,setRequest]=useState({terms:""});
  const [result,setResult]=useState(null);
  useEffect(()=>{
    let live=true;
    async function search(){
      try {
        const {data,error}=await client.rpc("hub_search_reply_history",{
          p_ticket_key:ticketKey,p_terms:request.terms
        });
        if(error || !Array.isArray(data)) throw new Error();
        if(live) setResult({request,rows:data});
      } catch {
        if(live) setResult({request,error:true});
      }
    }
    search();
    return ()=>{live=false;};
  },[client,ticketKey,request]);
  const current=result?.request===request?result:null;
  const run=()=>setRequest({terms:terms.trim()});
  return <details className="past-search">
    <summary>Past tickets <span aria-live="polite">{!current?"Searching…":current.error?"Search unavailable":current.rows.length?current.rows.length+" related":"No close matches"}</span></summary>
    <p>Search synced Tutor Doctor Marketing conversations with a team reply before this request.</p>
    <div className="past-search-controls">
      <input aria-label="Search past tickets by topic" maxLength={300} value={terms} placeholder="Try a topic, e.g. missing Google review"
        onChange={e=>setTerms(e.target.value)} onKeyDown={e=>{if(e.key==="Enter"){e.preventDefault();run();}}}/>
      <button type="button" onClick={run}>Search</button>
    </div>
    <div role="status">{!current?"Searching past replies…":current.error?"History search didn’t finish. Try Search again.":!current.rows.length?"Searched synced history; no close matches. Try different keywords.":null}</div>
    {current?.rows?.map(r=><article key={r.number}><strong>{/^https:\/\//i.test(r.url||"")?<a href={r.url} target="_blank" rel="noreferrer">#{r.number} · {r.subject}</a>:<>#{r.number} · {r.subject}</>}</strong><p>{r.excerpt}</p></article>)}
  </details>;
}
