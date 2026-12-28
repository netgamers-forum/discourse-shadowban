import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import DButton from "discourse/ui-kit/d-button";
import { i18n } from "discourse-i18n";
import ShadowbanUserModal from "./modal/shadowban-user.gjs";

// Shown on the user's admin page
export default class ShadowbanControls extends Component {
  static shouldRender(args) {
    return args.model?.can_shadowban;
  }

  @service modal;

  @tracked shadowban = this.user.shadowban;
  @tracked saving = false;

  get user() {
    return this.args.outletArgs.model;
  }

  get endsAt() {
    return moment(this.shadowban.ends_at).format(i18n("dates.long_with_year"));
  }

  @action
  start() {
    this.modal.show(ShadowbanUserModal, {
      model: {
        userId: this.user.id,
        username: this.user.username,
        onSuccess: (shadowban) => (this.shadowban = shadowban),
      },
    });
  }

  @action
  async lift() {
    this.saving = true;
    try {
      await ajax(`/shadowban/${this.user.id}.json`, { type: "DELETE" });
      this.shadowban = null;
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.saving = false;
    }
  }

  <template>
    <section class="details shadowban-controls">
      <h1>{{i18n "shadowban.title"}}</h1>
      <div class="display-row {{if this.shadowban 'highlight-danger'}}">
        <div class="field">{{i18n "shadowban.shadowbanned"}}</div>
        <div class="value">
          {{#if this.shadowban}}
            {{i18n
              "shadowban.active"
              date=this.endsAt
              username=this.shadowban.created_by
            }}
          {{else}}
            {{i18n "no_value"}}
          {{/if}}
        </div>
        <div class="controls">
          {{#if this.shadowban}}
            <DButton
              class="btn-danger lift-shadowban"
              @action={{this.lift}}
              @disabled={{this.saving}}
              @icon="user-secret"
              @label="shadowban.lift"
            />
          {{else}}
            <DButton
              class="btn-danger start-shadowban"
              @action={{this.start}}
              @icon="user-secret"
              @label="shadowban.shadowban_user"
            />
            {{i18n "shadowban.explanation"}}
          {{/if}}
        </div>
      </div>
      {{#if this.shadowban}}
        <div class="display-row highlight-danger">
          <div class="field">{{i18n "shadowban.reason"}}</div>
          <div class="value shadowban-current-reason">
            {{this.shadowban.reason}}
          </div>
        </div>
      {{/if}}
    </section>
  </template>
}
