// Menu tiles, shared by the Home page header and by the pages that open from it. Requires auth.js first.
// The first part (QGPCTiles) holds the tile lists, who gets which tile, the drawing code and the "New" pills
// and waiting-count badges. home.html and the tile bar below both use it, so a tile is changed in one place.
window.QGPCTiles=(function(){
  var $=function(i){return document.getElementById(i)};
  var TIPS={"Beginner\u2019s Piecing Class": "Sign up for the class, see the class dates, and open your class materials.", "Beginner Class Coordinator": "Accept sign-ups and manage the class dates and materials.", "Reference Library": "Bylaws, policies, minutes, slide shows, patterns and more.", "Librarian": "Add and organize the documents in the Reference Library.", "Asset Manager": "Keep the list of the Guild\u2019s assets: what we own, how many, where each is, and what became of it.", "Board Meeting": "Agendas, minutes, financial reports and To-Do items for the Board.", "Programs & Workshops": "Get details about our programs and workshops planned for each month.", "Comfort Quilts": "Our outreach program. Learn about the organizations we support and get easy patterns.", "Stars and Stitches": "Our Stars and Stitches outreach program. See what is needed and the organizations we support.", "Bees": "Small groups that meet to sew together. Find one to join.", "Publicity Chair": "Edit the In the News page and post to What\u2019s New.", "Retreats": "See our retreats by year: dates, place, cost, and register.", "Our Community": "Sunshine & Shadows and other ways we care for each other.", "About our Guild": "Learn the purpose and history of our Guild.", "Newsletters": "Read the current newsletter and past issues.", "Block of the Month": "Sew along with the Guild. See the quilt and open each month\u2019s block pattern.", "BOM Coordinator": "Add the quilt photo, name and description, and a PDF for each month.", "Comfort Quilts Chair": "Update the Comfort Quilts page.", "Stars and Stitches Chair": "Update the Stars and Stitches page.", "Auction Tasks": "For this year's auction volunteers: quilts, bidders, bids, checkout and delivery.", "Auctions": "For all members: the auction date, how to donate a quilt, and the quilts donated.", "Auction Chair": "For whoever runs the auction: choose volunteers, open bidding and see reports.", "Beekeeper": "Update the list of bees.", "Workshop Registrations": "See who signed up for workshops and accept registrations.", "Program Chair": "Plan each month\u2019s program and workshop, update where and when we meet, and email all members.", "Sunshine & Shadows Review": "Approve or decline notes from members.", "Membership Chair": "Review new member requests and manage the membership database.", "Newsletter Chair": "Add, edit and delete newsletters.", "President\u2019s Page": "Post and edit Special Notices.", "Vice President\u2019s Page": "Speaker contact information and contracts."};
  var PUBLIC=[{l:'Programs & Workshops',i:'programs-and-workshops',href:'programs.html'},{l:'Beginner’s Piecing Class',i:'beginners-class',href:'beginners-class.html'},{l:'Comfort Quilts',i:'comfort-quilts',href:'comfort-quilts.html'},{l:'Stars and Stitches',i:'stars-and-stitches',href:'stars-and-stitches.html'},{l:'Our Community',i:'our-community',href:'our-community.html'},{l:'Reference Library',i:'library',href:'library.html'},{l:'About our Guild',i:'about-our-guild',href:'about-guild.html'}];
  var MEMBER=[{l:'Programs & Workshops',i:'programs-and-workshops',href:'programs.html'},{l:'Beginner’s Piecing Class',i:'beginners-class',href:'beginners-class.html'},{l:'Newsletters',i:'newsletters',href:'newsletters.html'},{l:'Block of the Month',i:'block-of-the-month',href:'block-of-the-month.html'},{l:'Member Directory',i:'member-directory',href:'directory.html'},{l:'Comfort Quilts',i:'comfort-quilts',href:'comfort-quilts.html'},{l:'Stars and Stitches',i:'stars-and-stitches',href:'stars-and-stitches.html'},{l:'Our Community',i:'our-community',href:'our-community.html'},{l:'Bees',i:'bees',href:'bees.html'},{l:'Retreats',i:'retreats',href:'retreats.html'},{l:'Auctions',i:'auctions',href:'auctions.html'},{l:'Reference Library',i:'library',href:'library.html'},{l:'About our Guild',i:'about-our-guild',href:'about-guild.html'}];
  var JOBS=[
    {l:'Board Meeting',i:'board',href:'board.html',r:[],board:1},
    {l:'Membership Chair',i:'membership',href:'membership.html',r:['membership_chair','superuser']},
    {l:'President’s Page',i:'presidents-page',href:'presidents-page.html',r:['president','vice_president'],adm:1},
    {l:'Vice President’s Page',i:'vice-president',href:'vice-president.html',r:['vice_president'],adm:1},
    {l:'Newsletter Chair',i:'newsletter-manager',href:'newsletter-manager.html',r:['newsletter_chair'],adm:1},
    {l:'Sunshine & Shadows Review',i:'sunshine-and-shadows-review',href:'sunshine-review.html',r:['sunshine_shadows_chair'],adm:1},
    {l:'Comfort Quilts Chair',i:'comfort-quilts-manager',href:'comfort-manager.html',r:['comfort_quilts_chair'],adm:1},
    {l:'Stars and Stitches Chair',i:'stars-chair-house-2',href:'stars-manager.html',r:['stars_and_stitches_chair'],adm:1},
    {l:'Beekeeper',i:'bees-manager',href:'bees-manage.html',r:['beekeeper'],adm:1},
    {l:'BOM Coordinator',i:'block-of-the-month-manager',href:'block-of-the-month-manage.html',r:['bom_chair'],adm:1},
    {l:'Beginner Class Coordinator',i:'beginners-class-manager',href:'beginners-manage.html',r:['beginner_class_coordinator'],adm:1},
    {l:'Librarian',i:'library',href:'library-manage.html',r:['librarian'],adm:1},
    {l:'Asset Manager',i:'asset-manager',href:'asset-manager.html',r:['asset_manager'],adm:1},
    {l:'Workshop Registrations',i:'workshop-registrations',href:'workshop-registrations.html',r:['workshop_chair'],adm:1},
    {l:'Program Chair',i:'program-planning',r:['program_chair'],adm:1,href:'program-chair.html'},
    {l:'Publicity Chair',i:'about',href:'publicity-chair.html',r:['publicity_chair'],adm:1},
    {l:'Retreat Chair',i:'retreats',href:'retreats-manage.html',r:['retreats_chair'],adm:1},
    {l:'Auction Tasks',i:'auction',href:'auction.html',r:[],auc:1},
    {l:'Committee Notes',i:'library-events',href:'auction-notes.html',r:[],anc:1},
    {l:'Auction Chair',i:'auction-chair',href:'auction-chair.html',r:['auction_chair'],adm:1},
    {l:'Site Administration',i:'site-administration',href:'admin.html',r:[],adm:1}];
  var PER_BAR=14;
  var NEWKEYS={'Programs & Workshops':['programs'],'Block of the Month':['bom'],'Newsletters':['newsletters'],'Member Directory':['directory'],'Comfort Quilts':['comfort'],'Stars and Stitches':['stars'],'Our Community':['sunshine','news'],'Retreats':['retreats'],'Bees':['bees'],'About our Guild':['about']};
  var safe=function(p){return Promise.resolve(p).catch(function(){});};
  var cur=location.pathname.split('/').pop()||'index.html';
  function tile(t){
    var li=document.createElement('li'),e=document.createElement('a');
    e.className='tile';e.href=t.href;
    if(t.href===cur)e.setAttribute('aria-current','page');
    var im=document.createElement('img');im.src='assets/tiles/'+t.i+'.svg';im.alt='';im.width=34;im.height=34;e.appendChild(im);
    var lab=document.createElement('span');lab.className='lab';lab.textContent=t.l;e.appendChild(lab);
    if(t.isNew&&!t.badge&&t.href!==cur){var nb=document.createElement('span');nb.className='badge';nb.textContent='New';nb.setAttribute('aria-label','New: something has changed on this page');e.appendChild(nb);}
    if(t.badge){var bd=document.createElement('span');bd.className='badge';bd.textContent=t.badge;bd.setAttribute('aria-label',t.badge+' '+(t.badgeLabel||(t.badge===1?'request waiting':'requests waiting')));e.appendChild(bd);}
    if(TIPS[t.l]){var tp=document.createElement('span');tp.className='tip';tp.setAttribute('role','tooltip');tp.textContent=TIPS[t.l];e.appendChild(tp);}
    li.appendChild(e);return li;
  }
  function fill(id,list){var u=$(id);u.textContent='';list.forEach(function(t){u.appendChild(tile(t));});}
  // Fills the bar; anything past barSize goes under the More button.
  function show(all,barSize){
    var bar=barSize||PER_BAR;
    fill('tilebar',all.slice(0,bar));
    if(all.length>bar){fill('more-areas',all.slice(bar));$('more-btn').classList.remove('hidden');}
  }
  function wireMore(){
    $('more-btn').addEventListener('click',function(){
      var o=$('more-areas').classList.toggle('hidden')===false;
      this.setAttribute('aria-expanded',o?'true':'false');
      $('more-chev').setAttribute('d',o?'M6 15l6-6 6 6':'M6 9l6 6 6-6');
      this.firstChild.nodeValue=o?'Less ':'More ';
    });
  }
  // The class tile: only when the coordinator has it on and there is room, or for someone signed up.
  var classOn=false,CLASS='beginners-class';
  function classCheck(){
    var sb=QGPC.sb,t=null;
    try{t=localStorage.getItem('qgpc_class_token');}catch(e){}
    var rpc=function(n,a){return Promise.resolve(sb.rpc(n,a)).then(function(r){return (r&&r.data)||{};},function(){return {};});};
    return Promise.all([rpc('class_tile'),t?rpc('class_student',{p_token:t}):Promise.resolve({}),QGPC.session()]).then(function(r){
      classOn=!!(r[0].tile||(!r[2]&&r[1].ok));return classOn;
    }).catch(function(){return false;});
  }
  function withClass(list){return classOn?list:list.filter(function(t){return t.i!==CLASS;});}
  // The Auctions tile shows once the Auction Chair opens the page (always for those who manage the auction).
  function member(who,auctionOpen){
    if(auctionOpen||who.isAdmin||who.has('auction_chair'))return withClass(MEMBER);
    return withClass(MEMBER).filter(function(t){return t.l!=='Auctions';});
  }
  // Tiles for visitors and inactive members; Auctions is added while the Auction Chair has the page open.
  function visitor(auctionOpen){
    var list=withClass(PUBLIC);return auctionOpen?list.concat([{l:'Auctions',i:'auctions',href:'auctions.html'}]):list;
  }
  // The job tiles for this person. who = what QGPC.acting() returns.
  function jobs(who,full,aucRoles){
    var has=who.has,isAdm=who.isAdmin;
    return !full?[]:JOBS.filter(function(j){
      if(j.anc)return !isAdm&&!has('auction_chair')&&aucRoles.indexOf('committee')>-1;   // auction committee members (the Chair and Administrators use the Auction Chair page)
      if(j.auc)return isAdm||has('auction_chair')||aucRoles.filter(function(k){return k!=='committee';}).length>0;   // this year's volunteers, and those who manage the auction
      if(j.board)return isAdm||who.roles.some(function(k){return k!=='superuser'&&k!=='administrator'&&k!=='bom_chair'&&k!=='librarian'&&k!=='beginner_class_coordinator';});
      if(isAdm&&(j.adm||(j.r.indexOf('superuser')>-1&&has('superuser'))))return true;
      return j.r.some(has);
    });
  }
  function newKeys(){
    if(typeof QGPCNew!=='undefined')return Promise.resolve(QGPCNew);
    return new Promise(function(res){var s=document.createElement('script');s.src='assets/js/newbadge.js?v=20261118f';s.onload=function(){res(typeof QGPCNew!=='undefined'?QGPCNew:null);};s.onerror=function(){res(null);};document.body.appendChild(s);});
  }
  // Sets the waiting-count badges and "New" pills. o = { jobs, member, full, isAdmin, aucRoles,
  // onBackupDue(data), onRoleYear(data) }. Resolves once they are all in.
  function badges(o){
    var sb=QGPC.sb,p=[];
    var one=function(l){return o.jobs.filter(function(j){return j.l===l;})[0];};
    var mt=one('Membership Chair'),cq=one('Comfort Quilts Chair'),pp=one('Stars and Stitches Chair'),sr=one('Sunshine & Shadows Review'),sa=one('Site Administration'),rt=one('Retreat Chair');
    // Quilt Entry volunteers review donations too; the count goes on their Auction Tasks tile (unless the Chair tile already has it).
    var ac=one('Auction Chair')||(o.aucRoles.indexOf('quilt')>-1?one('Auction Tasks'):null);
    var claims=function(t,rpc){p.push(safe(sb.rpc(rpc).then(function(r){var d=r&&r.data;if(Array.isArray(d))d=d[0];t.badge=(!r.error&&d)?(d.new_quilts||0)+(d.new_kits||0):0;t.badgeLabel='new claims';})));};
    if(ac)p.push(safe(sb.rpc('auction_donation_list').then(function(r){var n=(!r.error&&r.data)?r.data.length:0;ac.badge=n;ac.badgeLabel=n===1?'donated quilt to review':'donated quilts to review';})));
    if(rt)p.push(safe(sb.from('retreat_registrations').select('id',{count:'exact',head:true}).eq('seen_by_chair',false).then(function(r){var n=(!r.error&&r.count>0)?r.count:0;rt.badge=n;rt.badgeLabel=n===1?'new registration':'new registrations';})));
    var bc=one('Beginner Class Coordinator');
    if(bc)p.push(safe(sb.from('class_students').select('id',{count:'exact',head:true}).eq('status','pending').is('ended_on',null).then(function(r){bc.badge=(!r.error&&r.count>0)?r.count:0;bc.badgeLabel=bc.badge===1?'sign-up waiting':'sign-ups waiting';})));
    if(mt)p.push(safe(sb.from('membership_requests').select('id',{count:'exact',head:true}).in('status',['new','paid']).then(function(r){mt.badge=(!r.error&&r.count>0)?r.count:0;})));
    if(cq)claims(cq,'comfort_chair_counts');
    if(pp)claims(pp,'stars_chair_counts');
    if(sr)p.push(safe(sb.rpc('sunshine_pending_count').then(function(r){sr.badge=(!r.error&&r.data>0)?r.data:0;sr.badgeLabel='notes waiting';})));
    var reports=0,roleYear=false;   // both shown on Site Administration, with the backup reminder if one is due
    if(o.isAdmin&&sa){
      p.push(safe(sb.rpc('reported_messages_waiting').then(function(r){reports=(!r.error&&r.data>0)?r.data:0;})));
      p.push(safe(sb.rpc('backup_status').then(function(r){var d=r&&r.data;if(r.error||!d||!d.due)return;sa.badge='!';sa.badgeLabel='a backup is due';if(o.onBackupDue)o.onBackupDue(d);})));
      p.push(safe(sb.rpc('role_year_status').then(function(r){var d=r&&r.data;if(r.error||!d||d.confirmed)return;roleYear=true;if(o.onRoleYear)o.onRoleYear(d);})));
    }
    if(o.full)p.push(safe(newKeys().then(function(N){if(!N)return;return N.me().then(N.keys).then(function(nk){o.member.forEach(function(t){t.isNew=(NEWKEYS[t.l]||[]).some(function(k){return nk[k];});});});})));
    return Promise.all(p).then(function(){
      if(reports){sa.badgeLabel=(reports===1?'report waiting':'reports waiting')+(sa.badge?', and a backup is due':'');sa.badge=reports;}
      if(roleYear){sa.badgeLabel=sa.badge?sa.badgeLabel+', and board roles need confirming':'board roles need confirming';sa.badge=sa.badge||'!';}
    });
  }
  return {PUBLIC:PUBLIC,PER_BAR:PER_BAR,show:show,wireMore:wireMore,member:member,visitor:visitor,jobs:jobs,badges:badges,classCheck:classCheck};
})();

// The tile bar for pages other than Home (the same tiles, order, role rules, pills and badges).
// A page opts in with: <script src="assets/js/tilebar.js"></script> after auth.js. It adds the tile bar under the
// header, then loads navmenu.js so phones get the Menu button. Home has its own header, so this part skips it.
// For a signed-in person it also puts My Profile and Messages to the right of the tiles, as on Home. Sign out stays in the
// top row at the far right (after the Facebook and Home links); the old name block there is removed.
(function(){
  var head=document.querySelector('.site-head');if(!head)return;
  var wrap=head.querySelector('.wrap'),top=head.querySelector('.head-top');if(!wrap||!top||document.getElementById('tilebar'))return;
  var $=function(i){return document.getElementById(i)};
  var st=document.createElement('style');
  st.textContent='.tilebar .tile[aria-current="page"]{border-color:var(--cobalt);box-shadow:inset 0 0 0 2px var(--cobalt)}';
  document.head.appendChild(st);
  var box=document.createElement('div');
  box.innerHTML='<nav class="navbar" aria-label="Guild areas"><ul class="tilebar" id="tilebar"></ul>'+'<button type="button" class="tile morebtn hidden" id="more-btn" aria-expanded="false" aria-controls="more-areas">More <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path id="more-chev" d="M6 9l6 6 6-6"></path></svg></button>'+'</nav><ul class="tilebar morelist hidden" id="more-areas"></ul>';
  var ref=top.nextSibling;
  while(box.firstChild)top.parentNode.insertBefore(box.firstChild,ref);
  var tiles=window.QGPCTiles;
  function show(all,bar){
    tiles.show(all,bar);
    var s=document.createElement('script');s.src='assets/js/navmenu.js?v=20261118f';document.body.appendChild(s);
  }
  tiles.wireMore();
  var sb=QGPC.sb,safe=function(p){return Promise.resolve(p).catch(function(){});};
  function addAccount(m,full){
    var nav=head.querySelector('nav.navbar');if(!nav||$('tb-avatar'))return;
    var ha=head.querySelector('.head-actions');
    if(ha){var wh=ha.querySelector('.whoami');if(wh)wh.parentNode.removeChild(wh);}
    // Sign out lives in the top row, at the far right (after the Facebook and Home links), as on Home.
    if(!document.getElementById('out')){
      var top2=head.querySelector('.head-top');
      if(!ha&&top2){ha=document.createElement('nav');ha.className='head-actions';ha.setAttribute('aria-label','Account');top2.appendChild(ha);}
      if(ha){var ob=document.createElement('button');ob.type='button';ob.className='pill out';ob.id='tb-out';ob.textContent='Sign out';
        ob.addEventListener('click',function(){QGPC.signOut().then(function(){location.href='index.html';});});ha.appendChild(ob);}
    }
    var d=document.createElement('div');
    d.innerHTML='<span class="vdiv" aria-hidden="true"></span><span class="pstack">'
      +'<a class="tile pill prof" href="profile.html"><span class="avatar" id="tb-avatar" aria-hidden="true"></span><span class="lab">My Profile</span><span class="tip" role="tooltip">Update your photo, contact details and quilting interests.</span></a>'
      +'<a class="tile pill msg hidden" id="tb-msg" href="messages.html"><svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 5h16v11H9l-5 4z"></path></svg><span class="lab">Messages</span><span class="badge hidden" id="tb-msgbadge"></span><span class="tip" role="tooltip">Send and read private messages with other members.</span></a>'
      +'</span>';
    while(d.firstChild)nav.appendChild(d.firstChild);
    $('tb-avatar').textContent=((m.first_name||'?').charAt(0)+(m.last_name||'').charAt(0)).toUpperCase();
    if(!full)return;
    $('tb-msg').classList.remove('hidden');
    safe(QGPC.sb.from('members').select('photo_path').eq('id',m.id).limit(1).then(function(r){
      var ph=r.data&&r.data[0]&&r.data[0].photo_path;if(!ph)return;
      return QGPC.sb.storage.from('member-photos').createSignedUrl(ph,3600).then(function(x){
        if(!x.data||!x.data.signedUrl)return;
        var av=$('tb-avatar'),im=document.createElement('img');im.src=x.data.signedUrl;im.alt='';im.style.cssText='width:100%;height:100%;border-radius:50%;object-fit:cover';
        av.textContent='';av.appendChild(im);});
    }));
    safe(QGPC.sb.rpc('unread_message_count').then(function(r){
      var n=(!r.error&&r.data>0)?r.data:0,b=$('tb-msgbadge');b.textContent=n;b.classList.toggle('hidden',!n);
      b.setAttribute('aria-label',n+' unread '+(n===1?'message':'messages'));
    }));
  }
  function showPublic(){
    var go=function(r){tiles.classCheck().then(function(){show(tiles.visitor(!!(r&&r.data===true)));});};
    Promise.resolve(sb.rpc('auction_page_open')).then(go,function(){go();});
  }
  QGPC.me().then(function(me){
    var m=me.member;
    if(!m){showPublic();return;}
    return Promise.all([Promise.resolve(sb.rpc('auction_my_roles')).catch(function(){return {};}),Promise.resolve(sb.rpc('auction_page_open')).catch(function(){return {};}),Promise.resolve(sb.rpc('auction_on_committee')).catch(function(){return {};}),tiles.classCheck()]).then(function(two){
      var aucRoles=((two[0]&&two[0].data)||[]).slice();if(two[2]&&two[2].data===true)aucRoles.push('committee');
      var who=QGPC.acting(me.held);
      var full=who.isAdmin||m.status==='active'||m.status==='grace';   // Inactive members are treated like visitors
      addAccount(m,full);
      var jobs=tiles.jobs(who,full,aucRoles),member=tiles.member(who,!!(two[1]&&two[1].data===true));
      return tiles.badges({jobs:jobs,member:member,full:full,isAdmin:who.isAdmin,aucRoles:aucRoles}).then(function(){
        if(!full){showPublic();return;}
        show(jobs.concat(member),who.isAdmin?jobs.length:tiles.PER_BAR);
      });
    });
  }).catch(function(){show(tiles.visitor(false));});
})();
