import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import withEventValue from "discourse/helpers/with-event-value";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import { extendedDefaultTimeShortcuts } from "discourse/lib/time-shortcut";
import DButton from "discourse/ui-kit/d-button";
import DFutureDateInput from "discourse/ui-kit/d-future-date-input";
import DModal from "discourse/ui-kit/d-modal";
import { i18n } from "discourse-i18n";

// Model: userId, username and an optional onSuccess callback
export default class ShadowbanUser extends Component {
  @service currentUser;

  @tracked endsAt;
  @tracked reason = "";
  @tracked saving = false;
  @tracked flash;

  // Has to be built only once, because DFutureDateInput adds "custom" to it
  durations = this.buildDurations();

  get messageDelay() {
    return this.currentUser.shadowban_message_delay_days;
  }

  get submitDisabled() {
    return this.saving || !this.endsAt || !this.reason.trim();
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
        `/shadowban/${this.args.model.userId}.json`,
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
    <DModal
      class="shadowban-user-modal"
      @closeModal={{@closeModal}}
      @flash={{this.flash}}
      @title={{i18n "shadowban.modal.title" username=@model.username}}
    >
      <:body>
        <p>{{i18n "shadowban.modal.explanation"}}</p>
        <DFutureDateInput
          class="shadowban-until"
          @clearable={{false}}
          @customShortcuts={{this.durations}}
          @input={{this.endsAt}}
          @label="shadowban.modal.duration"
          @onChangeInput={{fn (mut this.endsAt)}}
        />
        <label for="shadowban-reason">{{i18n "shadowban.modal.reason"}}</label>
        <p
          class="shadowban-reason-notice
            {{if this.messageDelay 'alert alert-warning'}}"
          id="shadowban-reason-notice"
        >
          {{#if this.messageDelay}}
            {{i18n
              "shadowban.modal.reason_shared"
              count=this.messageDelay
              username=@model.username
            }}
          {{else}}
            {{i18n "shadowban.modal.reason_private"}}
          {{/if}}
        </p>
        <textarea
          aria-describedby="shadowban-reason-notice"
          class="shadowban-reason"
          id="shadowban-reason"
          maxlength="1000"
          rows="4"
          {{on "input" (withEventValue (fn (mut this.reason)))}}
        >{{this.reason}}</textarea>
      </:body>
      <:footer>
        <DButton
          class="btn-danger perform-shadowban"
          @action={{this.submit}}
          @disabled={{this.submitDisabled}}
          @icon="user-secret"
          @label="shadowban.shadowban_user"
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
