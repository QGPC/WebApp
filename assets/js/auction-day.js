// Auction Day sign-ups: shared by the members' sign-up page and the Coordinator's sheet (see supabase/102).
window.QGPCAuctionDay={
  el:function(t,cls,txt){var e=document.createElement(t);if(cls)e.className=cls;if(txt!=null)e.textContent=txt;return e;},
  time:function(s){
    if(!s)return '';if(s==='12:00')return 'Noon';
    var h=+s.slice(0,2);return ((h%12)||12)+':'+s.slice(3,5)+(h<12?' a.m.':' p.m.');
  },
  range:function(a,b){return a?this.time(a)+' to '+this.time(b):'Time to be announced';},
  date:function(s){return s?new Date(s+'T12:00:00').toLocaleDateString('en-US',{weekday:'long',month:'long',day:'numeric'}):'';},
  mine:function(j){return j.people.filter(function(p){return p.mine;})[0];}
};
