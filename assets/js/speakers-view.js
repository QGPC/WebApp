// Read-only "Programs" view for the Reference Library: the same month list and details as the
// Vice President's Page, without phone, email or address, and with nothing to add or change. The database decides what each person receives.
(function(){
  var CSS=".spv{display:flex;flex-direction:column;gap:14px}\n.spv .top{display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap}\n.spv .top h2{margin:0;font:400 var(--fs-xl) 'Young Serif',Georgia,serif}\n.spv .yr{display:flex;align-items:center;gap:6px;background:#fff;border:1px solid var(--edge);border-radius:999px;padding:3px}\n.spv .yr b{min-width:64px;text-align:center}\n.spv .yr button{width:44px;height:44px;border:0;border-radius:999px;background:var(--mist);color:var(--cobalt);font-size:22px;cursor:pointer}\n.spv .yr button:disabled{opacity:.35;cursor:default}\n.spv .split{display:flex;flex-wrap:wrap;gap:16px;align-items:flex-start}\n.spv .split.hidden{display:none}\n.spv .mlist{flex:1 1 216px;display:flex;flex-direction:column;gap:6px}\n.spv .mbtn{min-height:46px;padding:6px 14px;border-radius:12px;border:1px solid var(--stone);background:#fff;color:var(--ink);font:500 var(--fs-md) var(--sans);cursor:pointer;display:flex;align-items:center;gap:10px;text-align:left}\n.spv .mbtn b{flex:0 0 38px;font-weight:700}\n.spv .mbtn span{min-width:0;overflow-wrap:anywhere}\n.spv .mbtn.empty{background:var(--sand);border-color:var(--edge);color:var(--muted)}\n.spv .mbtn[aria-pressed=\"true\"]{background:var(--cobalt);border-color:var(--cobalt);color:#fff}\n.spv .det{flex:999 1 460px;min-width:0;background:#fff;border:1px solid var(--edge);border-radius:16px;padding:16px 20px;display:flex;flex-direction:column;gap:12px;box-sizing:border-box;scroll-margin-top:12px}\n.spv .det h3{margin:0;font:400 var(--fs-xl) 'Young Serif',Georgia,serif}\n.spv .det .none{margin:0;color:var(--muted)}\n.spv .sp{display:flex;flex-wrap:wrap;gap:8px 28px;align-items:flex-start}\n.spv .sp+.sp{border-top:1px solid var(--edge);padding-top:12px}\n.spv .sp .who{flex:0 1 230px;min-width:0;display:flex;flex-direction:column;gap:3px}\n.spv .sp .info{flex:0 1 auto;box-sizing:border-box;border-left:1px solid var(--edge);padding-left:28px;min-width:0;max-width:100%;display:flex;flex-direction:column;align-items:flex-start}\n.spv .sp .sr{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap}\n.spv .sp h4{margin:0;font-size:var(--fs-sm);letter-spacing:.08em;text-transform:uppercase;color:var(--muted-dark)}\n.spv .sp .nm{font-size:var(--fs-lg);font-weight:700}\n.spv .sp .row{display:flex;gap:7px;align-items:center;min-height:32px;max-width:100%;position:relative}\n.spv .sp .row svg{flex:0 0 auto;color:var(--muted)}\n.spv .sp .row a{font-weight:600;min-width:0;overflow-wrap:anywhere}\n.spv .sp .addr{white-space:pre-line;min-width:0}\n.spv .sp .btns{display:flex;gap:10px;flex-wrap:wrap;margin-top:6px}\n.spv .log{border-top:1px solid var(--edge);padding-top:12px;display:flex;flex-direction:column;gap:8px}\n.spv .log h4{margin:0;font-size:var(--fs-sm);letter-spacing:.08em;text-transform:uppercase;color:var(--muted-dark)}\n.spv .log ul{list-style:none;margin:0;padding:0;display:flex;flex-direction:column;gap:8px}\n.spv .log li{background:var(--cream);border:1px solid var(--edge);border-radius:12px;padding:2px 6px 2px 12px;display:flex;align-items:center;gap:4px 14px;flex-wrap:wrap}\n.spv .log time{font-size:var(--fs-sm);font-weight:600;color:var(--muted-dark)}\n.spv .log .txt{flex:1 1 220px;min-width:0;white-space:pre-wrap;overflow-wrap:anywhere}\n.spv .top{justify-content:flex-end}\n@media (max-width:640px){.spv .sp .info{border-left:0;padding-left:0}}";
  var MON=['January','February','March','April','May','June','July','August','September','October','November','December'];
  function el(tag,cls,txt){var e=document.createElement(tag);if(cls)e.className=cls;if(txt!=null)e.textContent=txt;return e;}
  function view(){
    if(!document.getElementById('spv-css')){var st=el('style',null,CSS);st.id='spv-css';document.head.appendChild(st);}
    var sb=QGPC.sb,root=el('div','spv'),top=el('div','top'),yr=el('div','yr'),prev=el('button',null,'\u2039'),lab=el('b'),next=el('button',null,'\u203a');
    prev.type=next.type='button';prev.setAttribute('aria-label','Previous year');next.setAttribute('aria-label','Next year');lab.setAttribute('aria-live','polite');
    yr.appendChild(prev);yr.appendChild(lab);yr.appendChild(next);top.appendChild(yr);
    var status=el('p',null,'Loading\u2026');status.setAttribute('role','status');status.style.margin='0';
    var split=el('div','split hidden'),L=el('div','mlist'),D=el('section','det');D.setAttribute('aria-live','polite');
    split.appendChild(L);split.appendChild(D);root.appendChild(status);root.appendChild(split);
    function say(t,bad){status.textContent=t;status.className=bad?'msg err':'';status.classList.toggle('hidden',!t);}
    var contacts=[],files=[],planned=[],notes=[],year,years=[],sel=0;
    function open_(f){
      var w=window.open('','_blank');say('');
      sb.storage.from('speaker-contracts').createSignedUrl(f.path,300).then(function(x){
        if(x.error||!x.data){if(w)w.close();say('That contract could not be opened. Please try again.',true);return;}
        if(w){w.opener=null;w.location.href=x.data.signedUrl;}else location.href=x.data.signedUrl;
      });
    }
    function key(y,i){return y+'-'+(i<9?'0':'')+(i+1)+'-01';}
    function find(list,m,kind){return list.filter(function(x){return x.month_on===m&&x.kind===kind;});}
    function has(m){return [planned,contacts,files,notes].some(function(A){return A.some(function(x){return x.month_on===m;});});}
    function label(m){
      var p=find(planned,m,'program')[0]||{},c=find(contacts,m,'program')[0]||{},w=find(planned,m,'workshop')[0]||{};
      return p.name||c.name||p.title||w.name||w.title||'';
    }
  var IC={Website:'<circle cx="12" cy="12" r="10"/><path d="M2 12h20M12 2a15 15 0 0 1 0 20M12 2a15 15 0 0 0 0 20"/>'};
  function row(d,lab,node){
    var r=el('div','row');r.title=lab;
    r.innerHTML='<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">'+IC[lab]+'</svg>';
    r.appendChild(el('span','sr',lab+': '));r.appendChild(node);d.appendChild(r);
  }
    function link(text,href){var a=el('a',null,text);a.href=href;return a;}
    function part(m,kind){
      var s=find(planned,m,kind)[0],c=find(contacts,m,kind)[0],fs=find(files,m,kind);
      if(!s&&!c&&!fs.length)return null;
      var same=kind==='workshop'&&s&&s.same_speaker;
      var d=el('div','sp'),who=el('div','who'),info=el('div','info');d.appendChild(who);
      who.appendChild(el('h4',null,(kind==='program'?'Program':'Workshop')+(s&&s.status==='draft'?' (draft)':'')));
      var nm=(s&&s.name)||(c&&c.name);
      if(nm&&!same)who.appendChild(el('div','nm',nm));
      if(s&&s.title)who.appendChild(el('div',null,s.title));
      if(s&&!same&&/^https?:\/\//i.test(s.website||'')){
        var wl=link(s.website.replace(/^https?:\/\/(www\.)?/i,'').replace(/\/$/,''),s.website);wl.target='_blank';wl.rel='noopener noreferrer';row(info,'Website',wl);
      }
      if(fs.length){
        var box=el('div','btns');
        fs.forEach(function(f,i){var b=el('button','nbtn solid','View contract'+(fs.length>1?' ('+(i+1)+' of '+fs.length+')':''));b.type='button';b.title=f.file_name;b.onclick=function(){open_(f);};box.appendChild(b);});
        info.appendChild(box);
      }
      if(info.children.length)d.appendChild(info);
      return d;
    }
    function log(m){
      var mine=notes.filter(function(x){return x.month_on===m;});
      if(!mine.length)return null;
      var d=el('div','log'),ul=el('ul');d.appendChild(el('h4',null,'Contact log'));
      mine.forEach(function(x){
        var li=el('li'),t=el('time',null,new Date(x.created_at).toLocaleString('en-US',{month:'short',day:'numeric',year:'numeric',hour:'numeric',minute:'2-digit'}));
        t.dateTime=x.created_at;li.appendChild(t);li.appendChild(el('div','txt',x.note));ul.appendChild(li);
      });
      d.appendChild(ul);return d;
    }
    function draw(){
      L.textContent='';D.textContent='';lab.textContent=year;
      prev.disabled=years.indexOf(year)<=0;next.disabled=years.indexOf(year)>=years.length-1;
      MON.forEach(function(n,i){
        var t=label(key(year,i)),b=el('button','mbtn'+(t?'':' empty'));b.type='button';
        b.setAttribute('aria-pressed',i===sel?'true':'false');
        b.setAttribute('aria-label',n+(t?', '+t:', no speaker entered'));
        b.appendChild(el('b',null,n.slice(0,3)));b.appendChild(el('span',null,t));
        b.onclick=function(){
          sel=i;say('');draw();L.children[i].focus({preventScroll:true});
          if(D.offsetTop>L.offsetTop+20)D.scrollIntoView({behavior:'smooth',block:'start'});
        };
        L.appendChild(b);
      });
      var m=key(year,sel),p=part(m,'program'),w=part(m,'workshop'),g=log(m);
      D.appendChild(el('h3',null,MON[sel]+' '+year));
      if(p)D.appendChild(p);if(w)D.appendChild(w);
      if(!p&&!w)D.appendChild(el('p','none','No speaker has been entered for this month.'));
      if(g)D.appendChild(g);
    }
    function firstMonth(y){
      var now=new Date(),from=y===now.getFullYear()?now.getMonth():0,i;
      for(i=from;i<12;i++)if(has(key(y,i)))return i;
      for(i=from-1;i>=0;i--)if(has(key(y,i)))return i;
      return from;
    }
    function go(y){year=y;sel=firstMonth(y);say('');draw();}
    Promise.all([sb.from('speaker_contacts').select('month_on,kind,name'),sb.from('speaker_contracts').select('*').order('created_at'),sb.rpc('speaker_list'),
      sb.from('speaker_contact_log').select('*').order('created_at',{ascending:false})]).then(function(r){
      if(r[0].error||r[1].error||r[2].error){say('This list could not be loaded. Please refresh and try again.',true);return;}
      contacts=r[0].data||[];files=r[1].data||[];planned=r[2].data||[];notes=r[3].error?[]:(r[3].data||[]);
      var now=new Date().getFullYear(),ys={};ys[now]=1;
      contacts.concat(files,planned,notes).forEach(function(x){ys[+String(x.month_on).slice(0,4)]=1;});
      years=Object.keys(ys).map(Number).sort(function(a,b){return a-b;});
      prev.onclick=function(){go(years[years.indexOf(year)-1]);};
      next.onclick=function(){go(years[years.indexOf(year)+1]);};
      root.insertBefore(top,status);split.classList.remove('hidden');go(now);
    },function(){say('This list could not be loaded. Please refresh and try again.',true);});
    return root;
  }
  window.QGPCSpeakers={view:view};
})();
