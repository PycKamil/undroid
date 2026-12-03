// SPDX-License-Identifier: MIT
// Compile-time stand-in for the framework class (build.sh only; nothing of it is shipped).
package android.os;
public interface IBinder { int FIRST_CALL_TRANSACTION = 1; int LAST_CALL_TRANSACTION = 0x00ffffff; int FLAG_ONEWAY = 1; }
