package uk.drache.spicychatqol.extensions;

import android.app.Activity;
import android.app.AlertDialog;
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
    private boolean canBack;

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
        button(bar,"Back",()-> { if(active!=null && canBack) active.goBack(); });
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
        initial.loadUri(HOME);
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
            }
            @Override public void onCanGoBack(GeckoSession s,boolean value) { if(s==active) canBack=value; }
            @Override public GeckoResult<GeckoSession> onNewSession(GeckoSession s,String url) {
                return allowed(url)?newRequestedTab():null;
            }
        });
        return session;
    }
    private GeckoResult<GeckoSession> newRequestedTab() {
        GeckoSession s=createTab();
        if(s==null) { notice("Close a tab before opening another."); return null; }
        // Gecko opens the returned session; attach on the next UI turn.
        attachRequested(s,0);
        return GeckoResult.fromValue(s);
    }
    private void attachRequested(GeckoSession s,int attempt) {
        view.postDelayed(()-> {
            if(isDestroyed()||!tabs.contains(s))return;
            if(s.isOpen())select(s);
            else if(attempt<20)attachRequested(s,attempt+1);
            else {tabs.remove(s);locations.remove(s);}
        },100);
    }
    private GeckoResult<GeckoSession> newPopup() {
        GeckoSession s=createTab();
        if(s==null){notice("Close a tab before opening an extension popup.");return null;}
        s.open(runtime);select(s);return GeckoResult.fromValue(s);
    }
    private void select(GeckoSession s) {
        if(s==null||!s.isOpen()||s==active)return;
        if(active!=null) { extensions.setTabActive(active,false); active.setActive(false); view.releaseSession(); }
        active=s; canBack=false; view.setSession(s); s.setActive(true); extensions.setTabActive(s,true);
        refreshExtensions();
    }
    private void showTabs() {
        String[] labels=tabs.stream().map(s-> {
            String u=locations.get(s); return (s==active?"● ":"")+(u==null?"New tab":String.valueOf(Uri.parse(u).getHost()));
        }).toArray(String[]::new);
        new AlertDialog.Builder(this).setTitle("Workspace tabs").setItems(labels,(d,i)->select(tabs.get(i)))
            .setNeutralButton("New tab",(d,w)-> { GeckoSession s=createTab(); if(s!=null){s.open(runtime);select(s);s.loadUri(HOME);} })
            .setPositiveButton("Close current",(d,w)-> { if(tabs.size()>1){ GeckoSession old=active; select(tabs.get(0)==old?tabs.get(1):tabs.get(0)); tabs.remove(old);locations.remove(old);old.close(); } }).show();
    }
    private void bind(WebExtension ext) {
        ext.setTabDelegate(new WebExtension.TabDelegate() {
            @Override public GeckoResult<GeckoSession> onNewTab(WebExtension source,WebExtension.CreateTabDetails details) {return newRequestedTab();}
            @Override public void onOpenOptionsPage(WebExtension source) {openOptions(source);}
        });
        ext.setActionDelegate(new WebExtension.ActionDelegate() {
            @Override public void onBrowserAction(WebExtension extension,GeckoSession session,WebExtension.Action action) {
                if(session==null||session==active) actions.put(extension.id,action);
            }
            @Override public GeckoResult<GeckoSession> onTogglePopup(WebExtension extension,WebExtension.Action action) {return newPopup();}
            @Override public GeckoResult<GeckoSession> onOpenPopup(WebExtension extension,WebExtension.Action action) {return newPopup();}
        });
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
                case 0: WebExtension.Action a=actions.get(ext.id); if(a!=null&&ext.metaData.enabled)a.click();else notice("No available toolbar action."); break;
                case 1: openOptions(ext);break;
                case 2: (ext.metaData.enabled?extensions.disable(ext,WebExtensionController.EnableSource.USER):extensions.enable(ext,WebExtensionController.EnableSource.USER)).accept(this::bind,e->notice("Could not change extension state."));break;
                case 3: extensions.update(ext).accept(updated->{if(updated!=null)bind(updated);notice(updated==null?"No update available.":"Extension updated.");},e->notice("Update failed or denied."));break;
                case 4: new AlertDialog.Builder(this).setTitle("Remove "+name(ext)+"?").setMessage("This removes its workspace extension data. Main app data is unaffected.")
                    .setNegativeButton("Cancel",null).setPositiveButton("Remove",(x,w)->extensions.uninstall(ext).accept(v->{actions.remove(ext.id);notice("Removed.");},e->notice("Remove failed."))).show();break;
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
    @Override protected void onPause(){if(active!=null)active.setActive(false);super.onPause();}
    @Override protected void onResume(){super.onResume();if(active!=null)active.setActive(true);}
    @Override protected void onDestroy(){
        extensions.setPromptDelegate(null);
        if(view!=null)view.releaseSession();
        for(GeckoSession s:tabs)if(s.isOpen())s.close();
        tabs.clear();super.onDestroy();
    }
}
