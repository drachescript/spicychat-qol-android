package uk.drache.spicychatqol.extensions;

import android.app.Activity;
import android.app.AlertDialog;
import android.app.Dialog;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.Toast;
import org.mozilla.geckoview.*;
import java.io.*;
import java.util.*;

/** Separate UID/profile: no access to the production Flutter storage or bridge. */
public final class WorkspaceActivity extends Activity {
    private static final String HOME = "https://spicychat.ai/";
    private static final String TOOLKIT = "https://addons.mozilla.org/firefox/downloads/latest/s-ai-toolkit/latest.xpi";
    private static final int IMPORT_XPI = 17, MAX_BYTES = 16 * 1024 * 1024, MAX_TABS = 3;
    private static GeckoRuntime runtime;
    private WebExtensionController extensions;
    private GeckoView view;
    private GeckoSession active;
    private final ArrayList<GeckoSession> tabs = new ArrayList<>();
    private final Map<String, WebExtension.Action> actions = new HashMap<>();
    private final Map<GeckoSession, String> locations = new HashMap<>();
    private boolean importing;
    private final Map<GeckoSession, Boolean> backs = new HashMap<>();
    private final Map<String, WebExtension> bound = new HashMap<>();
    private final Map<GeckoSession,Map<String,WebExtension.Action>> tabActions = new HashMap<>();
    private Dialog popup;
    private GeckoSession popupSession;
    private GeckoView popupView;
    private boolean resumed;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        if (runtime == null) runtime = GeckoRuntime.create(getApplicationContext(),
            new GeckoRuntimeSettings.Builder().remoteDebuggingEnabled(false).aboutConfigEnabled(false).build());
        extensions = runtime.getWebExtensionController();
        extensions.setPromptDelegate(new WebExtensionController.PromptDelegate() {
            @Override public GeckoResult<WebExtension.PermissionPromptResponse> onInstallPromptRequest(WebExtension ext,
                    String[] permissions, String[] origins, String[] collection) {
                GeckoResult<WebExtension.PermissionPromptResponse> result = new GeckoResult<>();
                consent(ext, permissions, origins, collection, allow -> result.complete(
                    new WebExtension.PermissionPromptResponse(allow, false, false)));
                return result;
            }
            @Override public GeckoResult<AllowOrDeny> onUpdatePrompt(WebExtension ext, String[] p, String[] o, String[] c) {
                return newPermission(ext,p,o,c);
            }
            @Override public GeckoResult<AllowOrDeny> onOptionalPrompt(WebExtension ext, String[] p, String[] o, String[] c) {
                return newPermission(ext,p,o,c);
            }
        });
        LinearLayout layout = new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);
        LinearLayout bar = new LinearLayout(this);
        button(bar,"Back",()-> { if(active!=null && Boolean.TRUE.equals(backs.get(active))) active.goBack(); });
        button(bar,"Home",()->active.loadUri(HOME));
        button(bar,"Tabs",this::showTabs);
        button(bar,"Extensions",this::showExtensions);
        layout.addView(bar);
        view = new GeckoView(this);
        layout.addView(view,new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,0,1));
        setContentView(layout);
        GeckoSession initial = createTab();
        initial.open(runtime);
        select(initial);
        initial.loadUri(restorable(getPreferences(MODE_PRIVATE).getString("last_route", HOME)));
        refreshExtensions();
    }

    private void button(LinearLayout bar,String text,Runnable action) {
        Button b=new Button(this); b.setText(text); b.setOnClickListener(v->action.run());
        bar.addView(b,new LinearLayout.LayoutParams(0,ViewGroup.LayoutParams.WRAP_CONTENT,1));
    }
    private void notice(String text) {
        if (!isFinishing() && !isDestroyed()) Toast.makeText(this,text,Toast.LENGTH_LONG).show();
    }
    private interface Decision { void done(boolean allow); }
    private String name(WebExtension ext) {
        return ext.metaData.name==null?ext.id:ext.metaData.name;
    }
    private void consent(WebExtension ext,String[] permissions,String[] origins,String[] collection,Decision done) {
        if(isFinishing()||isDestroyed()||Arrays.stream(collection).anyMatch(value->!"none".equals(value))) {
            done.done(false); notice("Data-collection permission denied by workspace policy."); return;
        }
        new AlertDialog.Builder(this).setTitle("Allow "+name(ext)+"?")
            .setMessage("Extensions may read or modify pages permitted below. They are independent third-party code.\n\nPermissions: "+
                Arrays.toString(permissions)+"\nSites: "+Arrays.toString(origins))
            .setPositiveButton("Allow",(d,w)->done.done(true)).setNegativeButton("Deny",(d,w)->done.done(false))
            .setOnCancelListener(d->done.done(false)).show();
    }
    private GeckoResult<AllowOrDeny> newPermission(WebExtension ext,String[] p,String[] o,String[] c) {
        GeckoResult<AllowOrDeny> result=new GeckoResult<>();
        consent(ext,p,o,c,allow->result.complete(allow?AllowOrDeny.ALLOW:AllowOrDeny.DENY));
        return result;
    }
    private boolean allowed(String url) {
        return url!=null && (url.equals("about:blank") || url.startsWith("moz-extension://") ||
            ("https".equalsIgnoreCase(Uri.parse(url).getScheme()) && Uri.parse(url).getHost()!=null));
    }
    // Persist only known first-party content routes; never persist login,
    // callback, query, fragment, extension or arbitrary external URLs.
    private static String restorable(String url) {
        if(url==null)return HOME;
        Uri u=Uri.parse(url);
        String host=u.getHost(), path=u.getEncodedPath();
        if(!"https".equals(u.getScheme())||!("spicychat.ai".equals(host)||"www.spicychat.ai".equals(host))||
            u.getUserInfo()!=null||u.getPort()!=-1||u.getEncodedQuery()!=null||u.getEncodedFragment()!=null||path==null)return HOME;
        if(!path.matches("/(?:chats/?|chat/[A-Za-z0-9_-]{1,128}/[A-Za-z0-9_-]{1,128}/?|(?:chatbot|creator|profile|lorebook|rulebook)/[A-Za-z0-9_-]{1,128}/?)?"))return HOME;
        return "https://"+host+path;
    }
    private void checkpoint() {
        if(active!=null && locations.containsKey(active))
            getPreferences(MODE_PRIVATE).edit().putString("last_route",restorable(locations.get(active))).apply();
    }
    private GeckoSession createTab() {
        if(tabs.size()>=MAX_TABS) return null;
        GeckoSession session=new GeckoSession();
        tabs.add(session);
        session.setNavigationDelegate(new GeckoSession.NavigationDelegate() {
            @Override public GeckoResult<AllowOrDeny> onLoadRequest(GeckoSession s, LoadRequest request) {
                return GeckoResult.fromValue(allowed(request.uri)?AllowOrDeny.ALLOW:AllowOrDeny.DENY);
            }
            @Override public void onLocationChange(GeckoSession s,String url,List<GeckoSession.PermissionDelegate.ContentPermission> p,Boolean gesture) {
                locations.put(s,url);
                if(s==active)checkpoint();
            }
            @Override public void onCanGoBack(GeckoSession s,boolean value) { backs.put(s,value); }
            @Override public GeckoResult<GeckoSession> onNewSession(GeckoSession s,String url) {
                return allowed(url)?newRequestedTab(true):null;
            }
        });
        bound.values().forEach(ext->bindSession(ext,session));
        return session;
    }
    private GeckoResult<GeckoSession> newRequestedTab(boolean activate) {
        GeckoSession s=createTab();
        if(s==null) { notice("Close a tab before opening another."); return null; }
        // Gecko opens the returned session; attach on the next UI turn.
        attachRequested(s,activate,0);
        return GeckoResult.fromValue(s);
    }
    private void attachRequested(GeckoSession s,boolean activate,int attempt) {
        view.postDelayed(()-> {
            if(isDestroyed()||!tabs.contains(s))return;
            if(s.isOpen()){if(activate)select(s);else s.setActive(false);}
            else if(attempt<20)attachRequested(s,activate,attempt+1);
            else {tabs.remove(s);locations.remove(s);backs.remove(s);tabActions.remove(s);}
        },100);
    }
    private GeckoResult<GeckoSession> newPopup() {
        if(!resumed||isFinishing()||isDestroyed())return null;
        if(popup!=null){closePopup();return null;}
        // A browser-action popup is not a tab. The original active page
        // remains visible to tabs.query and receives extension commands.
        GeckoSession s=new GeckoSession();
        s.setNavigationDelegate(new GeckoSession.NavigationDelegate(){
            @Override public GeckoResult<AllowOrDeny> onLoadRequest(GeckoSession session,LoadRequest request){
                return GeckoResult.fromValue(request.uri!=null&&request.uri.startsWith("moz-extension://")?AllowOrDeny.ALLOW:AllowOrDeny.DENY);
            }
            @Override public GeckoResult<GeckoSession> onNewSession(GeckoSession session,String url){
                return allowed(url)?newRequestedTab(true):null;
            }
        });
        s.open(runtime);
        GeckoView pv=new GeckoView(this);
        pv.setSession(s);s.setActive(true);
        Dialog dialog=new Dialog(this);
        dialog.setContentView(pv);
        popup=dialog;popupSession=s;popupView=pv;
        dialog.setOnDismissListener(d->closePopup());
        dialog.show();
        if(dialog.getWindow()!=null)dialog.getWindow().setLayout(
            ViewGroup.LayoutParams.MATCH_PARENT,ViewGroup.LayoutParams.MATCH_PARENT);
        return GeckoResult.fromValue(s);
    }
    private void closePopup() {
        Dialog d=popup; GeckoSession s=popupSession; GeckoView pv=popupView;
        popup=null;popupSession=null;popupView=null;
        if(d!=null){d.setOnDismissListener(null);d.dismiss();}
        if(pv!=null)pv.releaseSession();
        if(s!=null&&s.isOpen())s.close();
    }
    private boolean closeTab(GeckoSession old) {
        if(old==null||!tabs.contains(old)||tabs.size()<=1)return false;
        if(old==active){
            GeckoSession next=tabs.stream().filter(t->t!=old&&t.isOpen()).findFirst().orElse(null);
            if(next==null)return false;
            select(next);
        }
        tabs.remove(old);locations.remove(old);backs.remove(old);tabActions.remove(old);
        if(old.isOpen())old.close();
        return true;
    }
    private void select(GeckoSession s) {
        if(s==null||!s.isOpen()||s==active)return;
        if(active!=null) { extensions.setTabActive(active,false); active.setActive(false); view.releaseSession(); }
        closePopup();
        active=s; view.setSession(s); s.setActive(resumed); extensions.setTabActive(s,true);
        checkpoint();
    }
    private void showTabs() {
        String[] labels=tabs.stream().map(s-> {
            String u=locations.get(s); return (s==active?"● ":"")+(u==null?"New tab":String.valueOf(Uri.parse(u).getHost()));
        }).toArray(String[]::new);
        new AlertDialog.Builder(this).setTitle("Workspace tabs").setItems(labels,(d,i)->select(tabs.get(i)))
            .setNeutralButton("New tab",(d,w)-> { GeckoSession s=createTab(); if(s!=null){s.open(runtime);select(s);s.loadUri(HOME);} })
            .setPositiveButton("Close current",(d,w)-> { closeTab(active); }).show();
    }
    private void bindSession(WebExtension ext,GeckoSession session) {
        session.getWebExtensionController().setTabDelegate(ext,new WebExtension.SessionTabDelegate(){
            @Override public GeckoResult<AllowOrDeny> onCloseTab(WebExtension source,GeckoSession s) {
                return GeckoResult.fromValue(closeTab(s)?AllowOrDeny.ALLOW:AllowOrDeny.DENY);
            }
            @Override public GeckoResult<AllowOrDeny> onUpdateTab(WebExtension source,GeckoSession s,WebExtension.UpdateTabDetails details) {
                if(!tabs.contains(s)||(details.url!=null&&!allowed(details.url)))return GeckoResult.fromValue(AllowOrDeny.DENY);
                if(Boolean.TRUE.equals(details.active))select(s);
                return GeckoResult.fromValue(AllowOrDeny.ALLOW);
            }
        });
        session.getWebExtensionController().setActionDelegate(ext,actionDelegate());
    }
    private WebExtension.ActionDelegate actionDelegate() {
        return new WebExtension.ActionDelegate() {
            @Override public void onBrowserAction(WebExtension extension,GeckoSession session,WebExtension.Action action) {
                if(session==null) actions.put(extension.id,action);
                else if(tabs.contains(session))tabActions.computeIfAbsent(session,k->new HashMap<>()).put(extension.id,action);
            }
            @Override public GeckoResult<GeckoSession> onTogglePopup(WebExtension extension,WebExtension.Action action) {return newPopup();}
            @Override public GeckoResult<GeckoSession> onOpenPopup(WebExtension extension,WebExtension.Action action) {return newPopup();}
        };
    }
    private void bind(WebExtension ext) {
        if(isDestroyed()||isFinishing())return;
        bound.put(ext.id,ext);
        ext.setTabDelegate(new WebExtension.TabDelegate() {
            @Override public GeckoResult<GeckoSession> onNewTab(WebExtension source,WebExtension.CreateTabDetails details) {return (details.url==null||allowed(details.url))?newRequestedTab(!Boolean.FALSE.equals(details.active)):null;}
            @Override public void onOpenOptionsPage(WebExtension source) {openOptions(source);}
        });
        ext.setActionDelegate(actionDelegate());
        tabs.forEach(t->bindSession(ext,t));
    }
    private void refreshExtensions() { extensions.list().accept(items->items.forEach(this::bind),e->notice("Extension list unavailable.")); }
    private void openOptions(WebExtension ext) {
        String url=ext.metaData.optionsPageUrl;
        if(url==null||!url.startsWith("moz-extension://")){notice("No extension settings page.");return;}
        GeckoSession s=createTab(); if(s==null){notice("Close a tab first.");return;}
        s.open(runtime);select(s);s.loadUri(url);
    }
    private void install(String uri,File staging) {
        extensions.install(uri).accept(ext->{if(staging!=null)staging.delete();importing=false;bind(ext);notice("Installed "+name(ext));},
            e->{if(staging!=null)staging.delete();importing=false;notice("Install denied or unsupported. A valid signed Firefox extension is required.");});
    }
    private void showExtensions() {
        extensions.list().accept(items->{
            ArrayList<String> labels=new ArrayList<>();
            labels.add("Install S.AI Toolkit (official Firefox package)");
            labels.add("Import signed Firefox XPI");
            for(WebExtension ext:items) labels.add(name(ext)+" "+ext.metaData.version+(ext.metaData.enabled?" (enabled)":" (disabled)"));
            new AlertDialog.Builder(this).setTitle("Isolated extension workspace").setItems(labels.toArray(new String[0]),(d,i)->{
                if(i==0) {if(!importing){importing=true;install(TOOLKIT,null);}}
                else if(i==1) {if(!importing){Intent pick=new Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*").addCategory(Intent.CATEGORY_OPENABLE);startActivityForResult(pick,IMPORT_XPI);}}
                else manage(items.get(i-2));
            }).show();
        },e->notice("Could not list extensions."));
    }
    private void manage(WebExtension ext) {
        String[] options={"Open toolbar action","Open settings",ext.metaData.enabled?"Disable":"Enable","Check for update","Remove"};
        new AlertDialog.Builder(this).setTitle(name(ext)).setItems(options,(d,i)->{
            switch(i) {
                case 0: WebExtension.Action base=actions.get(ext.id);
                    WebExtension.Action a=tabActions.getOrDefault(active,Collections.emptyMap()).get(ext.id);
                    if(a==null)a=base;else if(base!=null)a=a.withDefault(base);
                    if(a!=null&&ext.metaData.enabled)a.click();else notice("No available toolbar action."); break;
                case 1: openOptions(ext);break;
                case 2: (ext.metaData.enabled?extensions.disable(ext,WebExtensionController.EnableSource.USER):extensions.enable(ext,WebExtensionController.EnableSource.USER)).accept(this::bind,e->notice("Could not change extension state."));break;
                case 3: extensions.update(ext).accept(updated->{if(updated!=null)bind(updated);notice(updated==null?"No update available.":"Extension updated.");},e->notice("Update failed or denied."));break;
                case 4: new AlertDialog.Builder(this).setTitle("Remove "+name(ext)+"?").setMessage("This removes its workspace extension data. Main app data is unaffected.")
                    .setNegativeButton("Cancel",null).setPositiveButton("Remove",(x,w)->extensions.uninstall(ext).accept(v->{actions.remove(ext.id);bound.remove(ext.id);tabActions.values().forEach(m->m.remove(ext.id));notice("Removed.");},e->notice("Remove failed."))).show();break;
            }
        }).show();
    }
    @Override protected void onActivityResult(int request,int result,Intent data) {
        super.onActivityResult(request,result,data);
        if(request!=IMPORT_XPI||result!=RESULT_OK||data==null||data.getData()==null||importing)return;
        importing=true;
        Uri uri=data.getData();
        new Thread(()->{
            File temp=null;
            try {
                temp=File.createTempFile("addon-", ".xpi",getCacheDir());
                try(InputStream in=getContentResolver().openInputStream(uri);OutputStream out=new FileOutputStream(temp)){
                    if(in==null)throw new IOException();
                    byte[] buffer=new byte[16384];int n,total=0;
                    while((n=in.read(buffer))!=-1){total+=n;if(total>MAX_BYTES)throw new IOException();out.write(buffer,0,n);}
                }
                File file=temp;
                runOnUiThread(()->{if(isDestroyed()||isFinishing()){file.delete();return;}install(Uri.fromFile(file).toString(),file);});
            } catch(Exception e){if(temp!=null)temp.delete();runOnUiThread(()->{importing=false;notice("Could not read XPI (maximum 16 MiB).");});}
        },"xpi-import").start();
    }
    @Override public void onBackPressed(){
        if(popup!=null){closePopup();return;}
        if(active!=null&&Boolean.TRUE.equals(backs.get(active))){active.goBack();return;}
        super.onBackPressed();
    }
    @Override protected void onPause(){resumed=false;checkpoint();closePopup();if(active!=null)active.setActive(false);super.onPause();}
    @Override protected void onResume(){super.onResume();resumed=true;if(active!=null)active.setActive(true);}
    @Override protected void onDestroy(){
        closePopup();
        extensions.setPromptDelegate(null);
        for(WebExtension ext:bound.values()){
            ext.setActionDelegate(null);ext.setTabDelegate(null);
            for(GeckoSession s:tabs){
                s.getWebExtensionController().setActionDelegate(ext,null);
                s.getWebExtensionController().setTabDelegate(ext,null);
            }
        }
        if(view!=null)view.releaseSession();
        for(GeckoSession s:tabs)if(s.isOpen())s.close();
        tabs.clear();bound.clear();actions.clear();tabActions.clear();backs.clear();locations.clear();super.onDestroy();
    }
}
