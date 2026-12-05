import { Controller } from "@hotwired/stimulus";

// Connects to data-controller="ruby-ui--tabs"
export default class extends Controller {
  static targets = ["trigger", "content"];
  static values = { active: String };

  connect() {
    // StudyTrack: wire ARIA tab semantics (ids, aria-controls/labelledby) once.
    const prefix = this.element.id || `tabs-${Math.random().toString(36).slice(2, 8)}`;
    this.triggerTargets.forEach((trigger) => {
      const value = trigger.dataset.value;
      const panel = this.contentTargets.find((el) => el.dataset.value == value);
      trigger.id ||= `${prefix}-tab-${value}`;
      if (panel) {
        panel.id ||= `${prefix}-panel-${value}`;
        trigger.setAttribute("aria-controls", panel.id);
        panel.setAttribute("aria-labelledby", trigger.id);
      }
    });

    if (!this.hasActiveValue && this.triggerTargets.length > 0) {
      this.activeValue = this.triggerTargets[0].dataset.value;
    }
    this.syncAria();
  }

  // Arrow keys move between tabs (automatic activation), Home/End jump to the ends.
  navigate(e) {
    const triggers = this.triggerTargets.filter((el) => !el.disabled && el.getAttribute("aria-disabled") !== "true");
    const index = triggers.indexOf(e.currentTarget);
    const next = { ArrowRight: index + 1, ArrowLeft: index - 1, Home: 0, End: triggers.length - 1 }[e.key];
    if (next === undefined || triggers.length === 0) return;

    e.preventDefault();
    const target = triggers[(next + triggers.length) % triggers.length];
    this.activeValue = target.dataset.value;
    target.focus();
  }

  syncAria() {
    this.triggerTargets.forEach((el) => {
      const active = el.dataset.value == this.activeValue;
      el.setAttribute("aria-selected", String(active));
      el.tabIndex = active ? 0 : -1;
    });
  }

  show(e) {
    this.activeValue = e.currentTarget.dataset.value;
  }

  activeValueChanged(currentValue, previousValue) {
    if (currentValue == "" || currentValue == previousValue) return;

    this.contentTargets.forEach((el) => {
      el.classList.add("hidden");
    });

    this.triggerTargets.forEach((el) => {
      el.dataset.state = "inactive";
    });

    this.activeContentTarget() &&
      this.activeContentTarget().classList.remove("hidden");
    this.activeTriggerTarget().dataset.state = "active";
    this.syncAria();
  }

  activeTriggerTarget() {
    return this.triggerTargets.find(
      (el) => el.dataset.value == this.activeValue,
    );
  }

  activeContentTarget() {
    return this.contentTargets.find(
      (el) => el.dataset.value == this.activeValue,
    );
  }
}
