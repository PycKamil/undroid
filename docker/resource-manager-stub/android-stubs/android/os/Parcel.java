// SPDX-License-Identifier: MIT
// Compile-time stand-in for the framework class (build.sh only; nothing of it is shipped).
package android.os;
public final class Parcel { public void writeNoException(){} public void writeInt(int v){} public void enforceInterface(String s){} public int dataSize(){return 0;} }
