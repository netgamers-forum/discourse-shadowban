import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { trustHTML } from "@ember/template";
import withEventValue from "discourse/helpers/with-event-value";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import { extendedDefaultTimeShortcuts } from "discourse/lib/time-shortcut";
import ComboBox from "discourse/select-kit/components/combo-box";
import DButton from "discourse/ui-kit/d-button";
import DFutureDateInput from "discourse/ui-kit/d-future-date-input";
import DModal from "discourse/ui-kit/d-modal";
import I18n, { i18n } from "discourse-i18n";

const CUSTOM = "custom";

// The same list as when suspending or silencing somebody
const REASONS = [
  "not_listening_to_staff",
  "consuming_staff_time",
  "combative",
  "in_wrong_place",
  "no_constructive_purpose",
  CUSTOM,
];

// Looks like the dialog to suspend a user. Model: user (an AdminUser) and onSuccess
export default class ShadowbanUser extends Component {
  @service currentUser;

  @tracked endsAt;
  @tracked selectedReason = CUSTOM;
  @tracked customReason = "";
  @tracked saving = false;
  @tracked flash;

  // Has to be built only once, because DFutureDateInput adds "custom" to it
  durations = this.buildDurations();
  reasons = REASONS.map((id) => ({
    id,
    name: i18n(`admin.user.suspend_reasons.${id}`),
  }));

  get isCustomReason() {
    return this.selectedReason === CUSTOM;
  }

  get reason() {
    return this.isCustomReason
      ? this.customReason.trim()
      : i18n(`admin.user.suspend_reasons.${this.selectedReason}`);
  }

  get messageDelay() {
    return this.currentUser.shadowban_message_delay_days;
  }

  get history() {
    const { penalty_counts, shadowban_count } = this.args.model.user;
    const others = I18n.messageFormat("admin.user.penalty_history_MF", {
      SUSPENDED: penalty_counts?.suspended,
      SILENCED: penalty_counts?.silenced,
    });
    return `${others} ${i18n("shadowban.modal.history", { count: shadowban_count })}`;
  }

  get submitDisabled() {
    return this.saving || !this.endsAt || !this.reason;
  }

  buildDurations() {
    const timezone = this.currentUser.user_option.timezone;
    const inOneMonth = moment.tz(timezone || moment.tz.guess()).add(1, "month");

    return [
      ...extendedDefaultTimeShortcuts(timezone).filter(({ time }) =>
        time?.isBefore(inOneMonth)
      ),
      {
        id: "shadowban_one_month",
        icon: "far-calendar-plus",
        label: "shadowban.modal.one_month",
        time: inOneMonth,
        timeFormatKey: "dates.long_no_year",
      },
    ];
  }

  @action
  async submit() {
    this.saving = true;
    this.flash = null;

    try {
      const { shadowban } = await ajax(
        `/shadowban/${this.args.model.user.id}.json`,
        {
          type: "POST",
          data: {
            ends_at: this.endsAt,
            reason: this.reason,
            send_message: !!this.messageDelay,
          },
        }
      );
      this.args.model.onSuccess?.(shadowban);
      this.args.closeModal();
    } catch (error) {
      this.flash = extractError(error);
    } finally {
      this.saving = false;
    }
  }

  <template>
    {{! suspend-user-modal is there for its styles }}
    <DModal
      class="shadowban-user-modal suspend-user-modal --large"
      @closeModal={{@closeModal}}
      @flash={{this.flash}}
      @title={{i18n "shadowban.modal.title"}}
    >
      <:body>
        <div class="penalty-duration-controls">
          <DFutureDateInput
            class="shadowban-until"
            @clearable={{false}}
            @customShortcuts={{this.durations}}
            @input={{this.endsAt}}
            @label="shadowban.modal.duration"
            @onChangeInput={{fn (mut this.endsAt)}}
          />
        </div>
        <div
          class="penalty-reason-visibility
            {{if this.messageDelay 'alert alert-warning'}}"
          id="shadowban-reason-notice"
        >
          {{#if this.messageDelay}}
            {{trustHTML
              (i18n "shadowban.modal.reason_shared" count=this.messageDelay)
            }}
          {{else}}
            {{trustHTML (i18n "shadowban.modal.reason_private")}}
          {{/if}}
        </div>
        <div class="penalty-reason-controls">
          <label id="shadowban-reason-title">
            {{i18n "shadowban.modal.reason"}}
          </label>
          <ComboBox
            class="shadowban-reason-select"
            @content={{this.reasons}}
            @onChange={{fn (mut this.selectedReason)}}
            @value={{this.selectedReason}}
          />
        </div>
        {{#if this.isCustomReason}}
          <div class="penalty-message-controls">
            <textarea
              aria-describedby="shadowban-reason-notice"
              aria-labelledby="shadowban-reason-title"
              class="shadowban-reason"
              maxlength="1000"
              {{on "input" (withEventValue (fn (mut this.customReason)))}}
            >{{this.customReason}}</textarea>
          </div>
        {{/if}}
        <p>{{i18n "shadowban.modal.explanation"}}</p>
        <div class="penalty-history">{{trustHTML this.history}}</div>
      </:body>
      <:footer>
        <DButton
          class="btn-danger perform-shadowban"
          @action={{this.submit}}
          @disabled={{this.submitDisabled}}
          @icon="user-secret"
          @label="shadowban.shadowban"
        />
        <DButton
          class="btn-flat d-modal-cancel"
          @action={{@closeModal}}
          @label="cancel"
        />
      </:footer>
    </DModal>
  </template>
}
