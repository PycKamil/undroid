package app.undroid.webview;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.os.Bundle;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;

/**
 * Default HOME. Trebuchet crash-loops when it binds widgets for apps we
 * stripped; this screen only starts other launcher activities.
 */
public class Home extends Activity {
	@Override
	protected void onCreate(Bundle savedInstanceState) {
		super.onCreate(savedInstanceState);
		LinearLayout root = new LinearLayout(this);
		root.setOrientation(LinearLayout.VERTICAL);
		root.setBackgroundColor(0xFF101418);
		root.setPadding(36, 72, 36, 36);

		TextView title = new TextView(this);
		title.setText("Undroid");
		title.setTextSize(26);
		title.setTextColor(0xFFFFFFFF);
		title.setGravity(Gravity.CENTER);
		title.setPadding(0, 0, 0, 28);
		root.addView(title);

		addApp(root, "Settings", new Intent("android.settings.SETTINGS"));
		addApp(root, "Install WebView", new Intent()
			.setClassName("app.undroid.webview", "app.undroid.webview.Install"));

		try {
			Intent query = new Intent(Intent.ACTION_MAIN);
			query.addCategory(Intent.CATEGORY_LAUNCHER);
			List<ResolveInfo> apps = getPackageManager().queryIntentActivities(query, 0);
			if (apps != null) {
				Collections.sort(apps, new Comparator<ResolveInfo>() {
					public int compare(ResolveInfo a, ResolveInfo b) {
						return String.valueOf(a.loadLabel(getPackageManager()))
							.compareToIgnoreCase(String.valueOf(b.loadLabel(getPackageManager())));
					}
				});
				for (int i = 0; i < apps.size(); i++) {
					ResolveInfo info = apps.get(i);
					if (info.activityInfo == null) continue;
					final String pkg = info.activityInfo.packageName;
					final String cls = info.activityInfo.name;
					if ("app.undroid.webview".equals(pkg)) continue;
					if ("com.android.launcher3".equals(pkg)) continue;
					String label = String.valueOf(info.loadLabel(getPackageManager()));
					addApp(root, label, new Intent(Intent.ACTION_MAIN)
						.addCategory(Intent.CATEGORY_LAUNCHER)
						.setClassName(pkg, cls));
				}
			}
		} catch (Throwable ignored) {
		}

		ScrollView scroll = new ScrollView(this);
		scroll.setLayoutParams(new ViewGroup.LayoutParams(
			ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
		scroll.addView(root);
		setContentView(scroll);
	}

	private void addApp(LinearLayout root, String label, final Intent intent) {
		Button b = new Button(this);
		b.setText(label);
		b.setTextSize(16);
		b.setLayoutParams(new LinearLayout.LayoutParams(
			ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
		b.setOnClickListener(new View.OnClickListener() {
			public void onClick(View v) {
				try {
					startActivity(intent);
				} catch (Throwable ignored) {
				}
			}
		});
		root.addView(b);
	}
}
