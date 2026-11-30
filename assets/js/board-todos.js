// Board To-Do List: shared by the member home card, the President's Page and the list page.
// Requires auth.js first.
(function(){
  var MONTHS=['January','February','March','April','May','June','July','August','September','October','November','December'];
  function el(t,cls,txt){var e=document.createElement(t);if(cls)e.className=cls;if(txt!=null)e.textContent=txt;return e;}
  function today(){return new Intl.DateTimeFormat('en-CA',{timeZone:'America/Chicago',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());}
  function nice(d){var p=d.split('-');return MONTHS[+p[1]-1].slice(0,3)+' '+(+p[2])+', '+p[0];}

  var T=window.QGPCTodos={
    ROLES:[],   // Board and committee chair roles, filled by load()
    // Group choices under "Assign to" (see supabase/66). Executive Board = sort order below 30.
    GROUPS:[
      {key:'all',label:'All',has:function(){return true;}},
      {key:'all_exec',label:'All Executive Board',has:function(r){return r.sort_order<30;}}
    ],
    // Is the task assigned to any of these role keys, by name or through a group?
    covers:function(t,keys){
      return keys.some(function(k){
        if(t.roles.indexOf(k)>-1)return true;
        return T.ROLES.some(function(r){return r.role_key===k&&T.GROUPS.some(function(g){return t.roles.indexOf(g.key)>-1&&g.has(r);});});
      });
    },
    MONTHS:MONTHS, el:el, nice:nice,
    // Home card choices: this month, or a run of 3 or 12 months starting with this one (may cross into next year).
    // -> {months:[{year,month}], label for the heading, within for "Nothing is assigned to you ..."}
    period:function(key,now){
      var n=key==='next12'?12:key==='next3'?3:1,months=[];
      for(var i=0;i<n;i++){var x=now.month-1+i;months.push({year:now.year+Math.floor(x/12),month:x%12+1});}
      var a=months[0],b=months[n-1];
      if(n===1){var one=MONTHS[a.month-1]+' '+a.year;return {months:months,label:one,within:'in '+MONTHS[a.month-1]};}
      var from=MONTHS[a.month-1]+(a.year===b.year?'':' '+a.year),to=MONTHS[b.month-1]+' '+b.year;
      return {months:months,label:from+' to '+to,within:'in the next '+n+' months'};
    },
    now:function(){var d=today();return {year:+d.slice(0,4),month:+d.slice(5,7)};},
    // Any Executive Board or committee chair role (everything except the two site administration roles).
    isBoard:function(roles){return roles.some(function(k){return k!=='superuser'&&k!=='administrator';});},
    // parity: 'even', 'odd' or null (any year)
    fits:function(parity,year){return !parity||(year%2===0)===(parity==='even');},
    applies:function(t,year){return year>=t.first_year&&(t.last_year==null||year<=t.last_year)&&T.fits(t.year_parity,year);},
    // -> {items, done:{'id|year':row}, checks:{'id|year':{role:row}}, holders:{role:[names]}}; rejects if the list cannot be read
    load:function(){
      var sb=QGPC.sb;
      return Promise.all([
        sb.from('board_todos').select('*').order('month').order('created_at'),
        sb.from('board_todo_done').select('*'),
        sb.rpc('about_leaders'),
        sb.from('roles').select('role_key,label,sort_order').order('sort_order'),
        sb.from('board_todo_checks').select('*')
      ]).then(function(r){
        if(r[0].error||r[1].error||r[3].error||r[4].error)throw (r[0].error||r[1].error||r[3].error||r[4].error);
        T.ROLES=(r[3].data||[]).filter(function(x){return x.sort_order>=10;});
        var done={},checks={},holders={};
        (r[4].data||[]).forEach(function(c){var k=c.todo_id+'|'+c.year;(checks[k]=checks[k]||{})[c.role_key]=c;});
        (r[1].data||[]).forEach(function(d){done[d.todo_id+'|'+d.year]=d;});
        ((r[2]&&r[2].data)||[]).forEach(function(x){(holders[x.role_key]=holders[x.role_key]||[]).push(x.first_name+' '+x.last_name);});
        return {items:r[0].data||[],done:done,checks:checks,holders:holders};
      });
    },
    assigned:function(t,holders){
      var groups=T.GROUPS.filter(function(g){return t.roles.indexOf(g.key)>-1;});
      return groups.map(function(g){return g.label;}).concat(
        T.ROLES.filter(function(r){return t.roles.indexOf(r.role_key)>-1;}).map(function(r){
          var n=holders&&holders[r.role_key];return r.label+(n?' ('+n.join(', ')+')':'');
        })).join(', ');
    },
    // The roles that must each check a task off (groups spelled out).
    required:function(t){return T.ROLES.filter(function(r){return T.covers(t,[r.role_key]);});},
    shown:{},   // which "all roles" lists are open, kept across reloads
    // One task for one year, with a check box for each assigned role.
    // o = {data, year, roles (of the viewer), manage, changed() reload, fail(text), yours: show a "Yours" tag}
    // The database decides who may check, and marks the task complete once every role is checked.
    row:function(t,o){
      var key=t.id+'|'+o.year,d=o.data.done[key],ck=o.data.checks[key]||{},now=T.now();
      var need=T.required(t),mine=T.covers(t,o.roles);
      var future=o.year>now.year||(o.year===now.year&&t.month>now.month);
      var li=el('li','td'+(d?' done':''));
      var body=el('div','td-body');
      var head=el('span','td-title',t.title);
      if(o.yours&&mine)head.appendChild(el('span','chip blue','Yours'));
      if(!d&&(o.year<now.year||(o.year===now.year&&t.month<now.month)))head.appendChild(el('span','chip rust','Not done'));
      body.appendChild(head);
      if(t.details)body.appendChild(el('span','td-sub',t.details));
      var groups=T.GROUPS.filter(function(g){return t.roles.indexOf(g.key)>-1;});
      if(groups.length)body.appendChild(el('span','td-sub','Assigned to: '+groups.map(function(g){return g.label;}).join(', ')));
      li.appendChild(body);
      if(future&&!d){
        // The database refuses a check before the month starts, so show no check boxes yet.
        if(!groups.length)body.appendChild(el('span','td-sub','Assigned to: '+T.assigned(t,o.data.holders)));
        body.appendChild(el('span','td-prog','Can be checked off starting '+MONTHS[t.month-1]+' 1'+(o.year===now.year?'':', '+o.year)+'.'));
        return li;
      }

      function names(k){return (o.data.holders&&o.data.holders[k])||[];}
      function failed(r){
        var m=r&&r.error&&r.error.code==='P0001'&&r.error.message;
        o.fail(m||'That did not save. Please refresh the page and try again.');
      }
      function send(fn,args,onFail){
        QGPC.sb.rpc(fn,args).then(function(r){if(r.error){onFail();failed(r);return;}o.changed();});
      }
      // Removing a check or reopening throws away names and dates, so ask first.
      function ask(question,yes,go,back){
        var cf=el('div','confirm');
        cf.appendChild(el('p',null,question));
        var row=el('div','saverow');
        var y=el('button','btn-del solid',yes);y.type='button';
        var k=el('button','btn-cancel','Keep it');k.type='button';
        k.onclick=function(){li.removeChild(cf);back();};
        y.onclick=function(){y.disabled=true;go(function(){y.disabled=false;});};
        row.appendChild(y);row.appendChild(k);cf.appendChild(row);li.appendChild(cf);y.focus();
      }
      function roleLine(r){
        var c=ck[r.role_key],can=o.manage||o.roles.indexOf(r.role_key)>-1;
        var lab=el('label','td-main');
        var box=el('input');box.type='checkbox';box.checked=!!c;box.disabled=!can;
        if(!can)box.title='Only that role, the President or Vice President can mark this.';
        var txt=el('span','td-body');
        var n=names(r.role_key);
        txt.appendChild(el('span','td-role',r.label+(n.length?' ('+n.join(', ')+')':' (vacant)')));
        if(c)txt.appendChild(el('span','td-by','Checked by '+(c.checked_name||'a former member')+' on '+nice(c.checked_on)));
        lab.appendChild(box);lab.appendChild(txt);
        var args={p_todo:t.id,p_year:o.year,p_role:r.role_key};
        box.addEventListener('change',function(){
          if(box.checked){
            box.disabled=true;
            send('check_board_todo',args,function(){box.checked=false;box.disabled=false;});
          }else{
            box.checked=true;box.disabled=true;
            ask('Remove the check for '+r.label+'? The name and date will be removed'+(d?', and the task will show as not done.':'.'),'Yes, remove it',
              function(retry){send('uncheck_board_todo',args,retry);},
              function(){box.disabled=false;box.focus();});
          }
        });
        var item=el('li');item.appendChild(lab);return item;
      }
      function list(roles){var u=el('ul','td-roles');roles.forEach(function(r){u.appendChild(roleLine(r));});return u;}

      var rows;
      if(d){
        // A completed task stays complete, so only the roles that did check it are listed.
        rows=need.filter(function(r){return ck[r.role_key];});
        T.ROLES.forEach(function(r){if(ck[r.role_key]&&rows.indexOf(r)<0)rows.push(r);});
        li.appendChild(el('span','td-by',rows.length?'Complete':'Completed by '+(d.completed_name||'a former member')+' on '+nice(d.completed_on)));
      }else{
        rows=need;
        if(need.length>1){
          var waiting=need.filter(function(r){return !ck[r.role_key];});
          li.appendChild(el('span','td-prog',(need.length-waiting.length)+' of '+need.length+' roles checked.'
            +(waiting.length<=4?' Waiting on: '+waiting.map(function(r){return r.label;}).join(', ')+'.':'')));
        }
      }
      if(rows.length>4){
        // Long lists: your own roles stay in view, the rest sit behind a button.
        var own=rows.filter(function(r){return o.roles.indexOf(r.role_key)>-1;});
        var rest=rows.filter(function(r){return own.indexOf(r)<0;});
        if(own.length)li.appendChild(list(own));
        var more=el('details','td-more');
        more.appendChild(el('summary',null,own.length?'Show the other '+rest.length+' roles':'Show all '+rest.length+' roles'));
        more.appendChild(list(rest));more.open=!!T.shown[key];
        more.addEventListener('toggle',function(){T.shown[key]=more.open;});
        li.appendChild(more);
      }else if(rows.length)li.appendChild(list(rows));

      if(d&&!rows.length&&o.manage){
        var re=el('button','nbtn','Mark as not done');re.type='button';re.setAttribute('aria-label','Mark '+t.title+' as not done');
        re.onclick=function(){
          re.disabled=true;
          ask('Mark this as not done? The name and date will be removed.','Yes, not done',
            function(retry){send('reopen_board_todo',{p_todo:t.id,p_year:o.year},retry);},
            function(){re.disabled=false;re.focus();});
        };
        li.appendChild(re);
      }
      return li;
    }
  };
})();
