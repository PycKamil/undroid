package android.content;

public class Intent {
	public static final String ACTION_MAIN = "android.intent.action.MAIN";
	public static final String CATEGORY_LAUNCHER = "android.intent.category.LAUNCHER";
	public static final String CATEGORY_HOME = "android.intent.category.HOME";
	public Intent() {}
	public Intent(String action) {}
	public Intent setClassName(String pkg, String cls) { return this; }
	public Intent addCategory(String category) { return this; }
}
