import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { action } from "@ember/object";
import { LinkTo } from "@ember/routing";
import { service } from "@ember/service";
import { modifier } from "ember-modifier";
import AdminUser from "discourse/admin/models/admin-user";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import DButton from "discourse/ui-kit/d-button";
import dAvatar from "discourse/ui-kit/helpers/d-avatar";
import { i18n } from "discourse-i18n";
import ShadowbanUserModal from "./modal/shadowban-user.gjs";

// The "Shadowbanned?" row on the user's admin page
export default class ShadowbanControls extends Component {
  static shouldRender(args) {
    return args.model?.can_shadowban;
  }

  @service modal;

  @tracked saving = false;
  @tracked place;

  // There is no outlet between the other penalties, so this makes a place in front of
  // "Silenced?". That row is always there, so Ember never replaces what it is next to.
  findPlace = modifier(() => {
    let row = document.querySelector(".user-suspended")?.nextElementSibling;
    if (row?.matches(".suspension-info")) {
      row = row.nextElementSibling;
    }
    if (!row) {
      return;
    }

    const place = document.createElement("div");
    // The second class gives the rows the same columns as the others
    place.className = "shadowban-controls admin-user__details";
    row.before(place);
    this.place = place;

    return () => place.remove();
  });

  get user() {
    return this.args.outletArgs.model;
  }

  @action
  start() {
    this.modal.show(ShadowbanUserModal, {
      model: {
        user: this.user,
        onSuccess: (shadowban) => this.user.set("shadowban", shadowban),
      },
    });
  }

  @action
  async lift() {
    this.saving = true;
    try {
      await ajax(`/shadowban/${this.user.id}.json`, { type: "DELETE" });
      this.user.set("shadowban", null);
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.saving = false;
    }
  }

  <template>
    <span hidden {{this.findPlace}}></span>
    {{#if this.place}}
      {{#in-element this.place}}
        {{#let @outletArgs.model.shadowban as |shadowban|}}
          <div class="display-row {{if shadowban 'highlight-danger'}}">
            <div class="field">{{i18n "shadowban.shadowbanned"}}</div>
            <div class="value">
              {{#if shadowban}}
                {{i18n "yes_value"}}
                {{i18n
                  "shadowban.until"
                  date=(formatEnd shadowban.ends_at)
                }}
              {{else}}
                {{i18n "no_value"}}
              {{/if}}
            </div>
            <div class="controls">
              {{#if shadowban}}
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
                  @label="shadowban.shadowban"
                />
              {{/if}}
              <span class="admin-user__permission-help">
                {{i18n "shadowban.explanation"}}
              </span>
            </div>
          </div>
          {{#if shadowban}}
            <div class="display-row highlight-danger shadowban-info">
              <div class="field">{{i18n "shadowban.shadowbanned_by"}}</div>
              <div class="value">
                {{#if shadowban.created_by}}
                  <LinkTo
                    @model={{toAdminUser shadowban.created_by}}
                    @route="adminUser"
                  >
                    {{dAvatar shadowban.created_by imageSize="tiny"}}
                    {{shadowban.created_by.username}}
                  </LinkTo>
                {{/if}}
              </div>
              <div class="controls">
                <b>{{i18n "shadowban.reason"}}</b>:
                <span class="full-reason">{{shadowban.reason}}</span>
              </div>
            </div>
          {{/if}}
        {{/let}}
      {{/in-element}}
    {{/if}}
  </template>
}

function formatEnd(date) {
  return moment(date).format(i18n("dates.long_with_year"));
}

// The link to the admin page does not work with plain data
function toAdminUser(data) {
  return AdminUser.create(data);
}
