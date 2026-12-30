"use client";

import React from "react";
import { Upload, X } from "lucide-react";

export function cn(...classes: Array<string | false | null | undefined>) {
  return classes.filter(Boolean).join(" ");
}

export function Button({
  variant = "primary",
  size = "md",
  className,
  ...props
}: React.ButtonHTMLAttributes<HTMLButtonElement> & {
  variant?: "primary" | "secondary" | "outline" | "ghost" | "destructive";
  size?: "sm" | "md";
}) {
  const base =
    "inline-flex items-center justify-center gap-2 font-medium rounded-full transition-colors disabled:opacity-50 disabled:pointer-events-none cursor-pointer";
  const variants = {
    primary: "bg-zinc-950 text-white hover:bg-zinc-800",
    secondary: "bg-zinc-100 text-zinc-900 hover:bg-zinc-200",
    outline: "border border-zinc-200 bg-white text-zinc-900 hover:bg-zinc-50",
    ghost: "text-zinc-600 hover:bg-zinc-100 hover:text-zinc-900",
    destructive: "bg-red-50 text-red-600 hover:bg-red-100 border border-red-200",
  };
  const sizes = {
    sm: "h-8 px-3.5 text-xs",
    md: "h-10 px-5 text-sm",
  };
  return <button className={cn(base, variants[variant], sizes[size], className)} {...props} />;
}

export function Input({ className, ...props }: React.InputHTMLAttributes<HTMLInputElement>) {
  return (
    <input
      className={cn(
        "w-full h-11 px-4 rounded-full border border-zinc-200 bg-white text-sm text-zinc-900 placeholder:text-zinc-400 focus:outline-none focus:ring-2 focus:ring-zinc-900/15 focus:border-zinc-400",
        className,
      )}
      {...props}
    />
  );
}

export function Badge({
  tone = "neutral",
  children,
  className,
}: {
  tone?: "success" | "warning" | "error" | "neutral";
  children: React.ReactNode;
  className?: string;
}) {
  const tones = {
    success: "bg-emerald-50 text-emerald-700 border-emerald-200",
    warning: "bg-amber-50 text-amber-700 border-amber-200",
    error: "bg-red-50 text-red-700 border-red-200",
    neutral: "bg-zinc-100 text-zinc-700 border-zinc-200",
  };
  return (
    <span className={cn("inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-medium border", tones[tone], className)}>
      {children}
    </span>
  );
}

export function Switch({ checked, onChange }: { checked: boolean; onChange: (v: boolean) => void }) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      onClick={() => onChange(!checked)}
      className={cn(
        "relative inline-flex h-6 w-11 shrink-0 rounded-full transition-colors cursor-pointer",
        checked ? "bg-zinc-950" : "bg-zinc-200",
      )}
    >
      <span
        className={cn(
          "inline-block h-5 w-5 rounded-full bg-white shadow transform transition-transform mt-0.5",
          checked ? "translate-x-5.5" : "translate-x-0.5",
        )}
      />
    </button>
  );
}

export function PillFileInput({
  placeholder,
  fileName,
  accept,
  onSelectFile,
}: {
  placeholder: string;
  fileName?: string;
  accept?: string;
  onSelectFile: (file: File) => void;
}) {
  const id = React.useId();
  return (
    <div className="flex items-center justify-between gap-2 h-12 pl-4 pr-1.5 rounded-full border border-zinc-200 bg-white">
      <span className={cn("text-sm truncate", fileName ? "text-zinc-900 font-medium" : "text-zinc-400")}>
        {fileName || placeholder}
      </span>
      <label
        htmlFor={id}
        className="inline-flex items-center gap-1.5 h-9 px-3.5 rounded-full bg-zinc-100 hover:bg-zinc-200 text-xs font-medium text-zinc-900 cursor-pointer shrink-0"
      >
        <Upload className="w-3.5 h-3.5" />
        Upload file
      </label>
      <input
        id={id}
        type="file"
        accept={accept}
        className="hidden"
        onChange={(e) => {
          const f = e.target.files?.[0];
          if (f) onSelectFile(f);
        }}
      />
    </div>
  );
}

export function RadioCard({
  selected,
  onClick,
  title,
  subtitle,
  right,
}: {
  selected: boolean;
  onClick: () => void;
  title: string;
  subtitle?: string;
  right?: React.ReactNode;
}) {
  return (
    <div
      role="radio"
      aria-checked={selected}
      tabIndex={0}
      onClick={onClick}
      onKeyDown={(e) => e.key === "Enter" && onClick()}
      className={cn(
        "flex items-center justify-between gap-3 p-3.5 rounded-2xl border transition-colors cursor-pointer",
        selected ? "border-zinc-900 bg-zinc-50/70" : "border-zinc-200 bg-white hover:bg-zinc-50/50",
      )}
    >
      <div className="flex items-start gap-3 min-w-0">
        <span
          className={cn(
            "mt-0.5 w-4 h-4 rounded-full border flex items-center justify-center shrink-0",
            selected ? "border-blue-600" : "border-zinc-300",
          )}
        >
          {selected && <span className="w-2 h-2 rounded-full bg-blue-600" />}
        </span>
        <div className="min-w-0">
          <div className="text-sm font-medium text-zinc-900 truncate">{title}</div>
          {subtitle && <div className="text-xs text-zinc-500 mt-0.5">{subtitle}</div>}
        </div>
      </div>
      {right}
    </div>
  );
}

export function SegmentedToggle({
  options,
  value,
  onChange,
}: {
  options: Array<{ value: string; label: string }>;
  value: string;
  onChange: (v: string) => void;
}) {
  return (
    <div className="p-1 rounded-2xl bg-zinc-100 grid grid-cols-2 gap-1">
      {options.map((o) => (
        <button
          key={o.value}
          type="button"
          onClick={() => onChange(o.value)}
          className={cn(
            "py-2 px-3 rounded-xl text-xs font-medium transition-all cursor-pointer",
            value === o.value ? "bg-white text-zinc-950 shadow-xs" : "text-zinc-500 hover:text-zinc-800",
          )}
        >
          {o.label}
        </button>
      ))}
    </div>
  );
}

export function Modal({
  open,
  onClose,
  title,
  description,
  children,
}: {
  open: boolean;
  onClose: () => void;
  title: string;
  description?: string;
  children: React.ReactNode;
}) {
  if (!open) return null;
  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-4 overflow-y-auto">
      <div className="w-full max-w-md rounded-3xl bg-white p-6 shadow-2xl border border-zinc-100 space-y-4 my-auto">
        <div className="flex items-start justify-between gap-3">
          <div>
            <h3 className="text-base font-semibold text-zinc-950">{title}</h3>
            {description && <p className="text-xs text-zinc-500 mt-1">{description}</p>}
          </div>
          <button
            type="button"
            onClick={onClose}
            className="w-8 h-8 rounded-full bg-zinc-100 hover:bg-zinc-200 flex items-center justify-center text-zinc-600 cursor-pointer shrink-0"
          >
            <X className="w-4 h-4" />
          </button>
        </div>
        {children}
      </div>
    </div>
  );
}

export async function fileToBase64(file: File): Promise<string> {
  const buf = await file.arrayBuffer();
  const bytes = new Uint8Array(buf);
  let bin = "";
  for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
  return btoa(bin);
}
