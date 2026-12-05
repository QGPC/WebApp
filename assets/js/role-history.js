// Board role history pages (role-*.html) and the yearly "confirm the board" reminder.
// The rules that count are in the database (supabase/78-board-role-history.sql). Requires auth.js first.
(function(){
  var H=window.QGPCRoleHistory={
    el:function(t,cls,txt){var e=document.createElement(t);if(cls)e.className=cls;if(txt!=null)e.textContent=txt;return e;},
    isAdminRole:function(k){return k==='superuser'||k==='administrator';},
    // the year still waiting to be confirmed, or null (Administrators and the Superuser only)
    waiting:function(){
      return Promise.resolve(QGPC.sb.rpc('role_year_status')).then(function(r){
        var d=r&&r.data;return (r.error||!d||d.confirmed)?null:d.year;
      }).catch(function(){return null;});
    },
    // a reminder box that stays until the year is confirmed; put before 'before' inside 'box'
    banner:function(box,before,links){
      return H.waiting().then(function(y){
        if(!y)return null;
        var s=H.el('section','blue-note');s.id='role-banner';s.setAttribute('role','alert');
        s.style.cssText='border-color:#E87446;background:#FCEEE9;justify-content:space-between;flex-wrap:wrap;align-items:center';
        var tx=H.el('div');tx.appendChild(H.el('h3',null,'Update board roles for '+y+', then confirm'));
        tx.appendChild(H.el('p',null,'Board history for '+y+' is not recorded until the role holders are confirmed.'));s.appendChild(tx);
        var acts=H.el('div');acts.style.cssText='display:flex;gap:10px;flex-wrap:wrap';
        (links||[['Assign Roles','roles.html'],['Review and confirm {year}','role-confirm.html']]).forEach(function(l,i,a){
          var n=H.el('a','nbtn'+(i===a.length-1?' solid':''),l[0].replace('{year}',y));n.href=l[1];
          n.style.cssText='display:inline-flex;align-items:center;text-decoration:none';acts.appendChild(n);
        });
        s.appendChild(acts);box.insertBefore(s,before);return y;
      });
    },
    csv:function(text){
      if(text.charCodeAt(0)===0xFEFF)text=text.slice(1);
      var first=text.split(/\r?\n/)[0]||'',d=(first.indexOf(',')<0&&first.indexOf(';')>=0)?';':(first.indexOf(',')<0&&first.indexOf('\t')>=0?'\t':',');
      var rows=[],row=[],f='',q=false,i=0,n=text.length,c;
      while(i<n){
        c=text.charAt(i);
        if(q){if(c==='"'){if(text.charAt(i+1)==='"'){f+='"';i+=2;continue;}q=false;i++;continue;}f+=c;i++;continue;}
        if(c==='"'&&f===''){q=true;i++;continue;}
        if(c===d){row.push(f);f='';i++;continue;}
        if(c==='\r'||c==='\n'){if(c==='\r'&&text.charAt(i+1)==='\n')i++;row.push(f);f='';rows.push(row);row=[];i++;continue;}
        f+=c;i++;
      }
      if(f!==''||row.length){row.push(f);rows.push(row);}
      return rows.filter(function(r){return r.some(function(x){return String(x).trim()!=='';});});
    },
    // spreadsheet rows (first row = headings) to the rows role_history_add takes
    fromSheet:function(rows){
      var COLS={year:['year'],role:['role','boardrole','position','office'],first_name:['firstname','first'],last_name:['lastname','last','surname'],
        email:['email','emailaddress'],note:['note','notes']};
      var map={};
      (rows[0]||[]).forEach(function(h,i){
        var n=String(h).toLowerCase().replace(/[^a-z]/g,'');
        Object.keys(COLS).forEach(function(k){if(map[k]===undefined&&COLS[k].indexOf(n)>=0)map[k]=i;});
      });
      var missing=['year','role','first_name','last_name'].filter(function(k){return map[k]===undefined;});
      var out=missing.length?[]:rows.slice(1).map(function(r){
        var o={};Object.keys(map).forEach(function(k){o[k]=String(r[map[k]]===undefined?'':r[map[k]]).trim();});return o;});
      return {rows:out,missing:missing.map(function(k){return {year:'Year',role:'Role',first_name:'First name',last_name:'Last name'}[k];})};
    },
    // "Jane Q Smith" or "Smith, Jane" to first and last name
    splitName:function(s){
      s=String(s||'').trim().replace(/\s+/g,' ');
      var c=s.indexOf(',');
      if(c>0)return {first_name:s.slice(c+1).trim(),last_name:s.slice(0,c).trim()};
      var p=s.lastIndexOf(' ');
      return p<0?{first_name:s,last_name:''}:{first_name:s.slice(0,p),last_name:s.slice(p+1)};
    },
    // every row of a query, past the 1000-row page limit
    all:function(make){
      var out=[];
      function page(from){return make().range(from,from+999).then(function(r){
        if(r.error)throw r.error;out=out.concat(r.data||[]);return (r.data||[]).length===1000?page(from+1000):out;});}
      return page(0);
    }
  };
})();
