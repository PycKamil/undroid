package android.view;

public class ViewGroup extends View {
	public ViewGroup(android.content.Context context) { super(context); }
	public void addView(View child) {}
	public static class LayoutParams {
		public static final int MATCH_PARENT = -1;
		public static final int WRAP_CONTENT = -2;
		public LayoutParams(int w, int h) {}
	}
}
