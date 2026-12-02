package android.view;

public class View {
	public View(android.content.Context context) {}
	public void setBackgroundColor(int color) {}
	public void setPadding(int l, int t, int r, int b) {}
	public void setOnClickListener(OnClickListener l) {}
	public void setLayoutParams(ViewGroup.LayoutParams params) {}
	public interface OnClickListener {
		void onClick(View v);
	}
}
