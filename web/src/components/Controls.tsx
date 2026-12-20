interface SwitchProps {
  checked: boolean;
  label: string;
  onChange: (checked: boolean) => void;
  disabled?: boolean;
}

export function Switch({ checked, label, onChange, disabled = false }: SwitchProps) {
  return (
    <button type="button" className="ios-switch" role="switch" aria-label={label} aria-checked={checked} disabled={disabled}
      onClick={() => onChange(!checked)}>
      <span aria-hidden="true" />
    </button>
  );
}

interface SegmentedControlProps<T extends string> {
  options: readonly { value: T; label: string }[];
  value: T;
  label: string;
  onChange: (value: T) => void;
  disabled?: boolean;
}

export function SegmentedControl<T extends string>({ options, value, label, onChange, disabled = false }: SegmentedControlProps<T>) {
  return (
    <div className="segmented-control" role="radiogroup" aria-label={label}>
      {options.map((option) => (
        <button key={option.value} type="button" role="radio" aria-checked={option.value === value}
          disabled={disabled} className={option.value === value ? 'is-selected' : undefined}
          onClick={() => onChange(option.value)}>
          {option.label}
        </button>
      ))}
    </div>
  );
}

interface NavRowProps {
  label: string;
  value?: string;
  expanded?: boolean;
  onClick: () => void;
}

/** A whole-row button with a chevron (iOS Settings disclosure row). */
export function NavRow({ label, value, expanded, onClick }: NavRowProps) {
  return (
    <button type="button" className="sheet-row sheet-nav-row" aria-expanded={expanded} onClick={onClick}>
      <span className="sheet-row-label">{label}</span>
      {value && <span className="sheet-row-value">{value}</span>}
      <span className="sheet-chevron" aria-hidden="true">›</span>
    </button>
  );
}
