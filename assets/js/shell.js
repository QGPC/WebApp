// Shared page start for signed-in pages. Requires auth.js first.
// QGPCShell.start({ need: function(ctx){ return true/false } }, function(ctx){ ... })
// ctx = { session, member, roles (as acting), held (really held), acting, has(key), isAdmin, isSuper, full }
(function(){
  var $=function(i){return document.getElementById(i)};
  window.QGPCShell={
    start:function(opts,ready){
      var out=$('out'); if(out)out.addEventListener('click',function(){QGPC.signOut().then(function(){location.href='index.html';});});
      QGPC.session().then(function(s){
        if(!s){location.href='index.html';return;}
        var maint=Promise.resolve(QGPC.sb.from('site_config').select('maintenance').limit(1)).catch(function(){return null;});
        return Promise.all([QGPC.me(),QGPC.sb.from('roles').select('role_key,label')]).then(function(res){
          var me=res[0],m=me.member,lab={};
          if(!m){location.href='home.html';return;}
          (res[1].data||[]).forEach(function(x){lab[x.role_key]=x.label;});
          var held=me.held,a=QGPC.acting(held),pick=a.pick,roles=a.roles,has=a.has;
          var ctx={session:s,member:m,roles:roles,held:held,acting:pick,has:has,isAdmin:a.isAdmin,isSuper:has('superuser'),
            full:a.isAdmin||m.status==='active'||m.status==='grace'};
          if($('who-name'))$('who-name').textContent=m.first_name+' '+m.last_name;
          if($('avatar'))$('avatar').textContent=((m.first_name||'?').charAt(0)+(m.last_name||'').charAt(0)).toUpperCase();
          if($('who-role'))$('who-role').textContent=pick?'Showing the site as '+(pick==='member'?'Member':(lab[pick]||pick)):(roles.length?roles.map(function(k){return lab[k]||k;}).join(', '):'Member');
          if(opts&&opts.need&&!opts.need(ctx)){location.href='home.html';return;}
          return QGPC.maintenanceGate(held,maint).then(function(blocked){if(!blocked)ready(ctx);});
        });
      });
    }
  };
})();
