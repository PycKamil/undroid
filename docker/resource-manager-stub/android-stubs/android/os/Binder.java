// SPDX-License-Identifier: MIT
// Compile-time stand-in for the framework class (build.sh only; nothing of it is shipped).
package android.os;
public class Binder implements IBinder {
  public Binder() {}
  public void attachInterface(IInterface owner, String descriptor) {}
  protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException { return false; }
  public static final void joinThreadPool() {}
}
