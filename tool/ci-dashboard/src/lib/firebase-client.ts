"use client";

import { getApps, initializeApp } from "firebase/app";
import { GoogleAuthProvider, getAuth, signInWithPopup, signOut, type User } from "firebase/auth";
import firebaseConfig from "../../firebase-applet-config.json";

const app = getApps().length ? getApps()[0] : initializeApp(firebaseConfig);
export const auth = getAuth(app);

export async function signInWithGoogle(): Promise<User> {
  if (typeof window !== "undefined" && window.location.hostname === "127.0.0.1") {
    const u = new URL(window.location.href);
    u.hostname = "localhost";
    window.location.replace(u.toString());
    throw new Error("Redirecting to localhost for Google Sign-In...");
  }
  const provider = new GoogleAuthProvider();
  const res = await signInWithPopup(auth, provider);
  return res.user;
}

export async function signOutUser(): Promise<void> {
  await signOut(auth);
}

export async function authFetch(input: string, init?: RequestInit): Promise<Response> {
  const user = auth.currentUser;
  const headers = new Headers(init?.headers || {});
  if (user) {
    const token = await user.getIdToken();
    headers.set("Authorization", `Bearer ${token}`);
  }
  return fetch(input, { ...init, headers });
}
