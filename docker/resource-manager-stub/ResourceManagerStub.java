// SPDX-License-Identifier: MIT
import android.os.*;
import java.lang.reflect.*;

/**
 * Stand-in for mediaserver's media.resource_manager, which the 32-bit strip
 * removes. Codec2 codecs register with that service when they are created and
 * fail without it. Every call is answered with success and nothing is ever
 * reclaimed: there is one app at a time and no hardware codecs to share.
 * Run as: CLASSPATH=<dex> app_process /system/bin ResourceManagerStub
 */
public class ResourceManagerStub extends Binder {
	static final String DESCRIPTOR = "android.media.IResourceManagerService";

	ResourceManagerStub() {
		attachInterface(null, DESCRIPTOR);
	}

	@Override
	protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
		if (code >= IBinder.FIRST_CALL_TRANSACTION && code <= IBinder.LAST_CALL_TRANSACTION) {
			if (reply != null) {
				reply.writeInt(0); // binder::Status OK
				reply.writeInt(0); // the bool result, false
			}
			return true;
		}
		return super.onTransact(code, data, reply, flags);
	}

	public static void main(String[] args) throws Exception {
		// ServiceManager and Looper are hidden API: by reflection
		String name = args.length > 0 ? args[0] : "media.resource_manager";
		Class.forName("android.os.ServiceManager").getMethod("addService", String.class, IBinder.class)
			.invoke(null, name, new ResourceManagerStub());
		System.out.println("registered " + name);
		Class<?> looper = Class.forName("android.os.Looper");
		looper.getMethod("prepareMainLooper").invoke(null);
		looper.getMethod("loop").invoke(null);
	}
}
