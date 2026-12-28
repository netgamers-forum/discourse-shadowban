import AdminUser from "discourse/admin/models/admin-user";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { withPluginApi } from "discourse/lib/plugin-api";
import { i18n } from "discourse-i18n";
import ShadowbanUserModal from "../components/modal/shadowban-user.gjs";
import ShadowbanControls from "../components/shadowban-controls.gjs";
import ShadowbanPostLabel from "../components/shadowban-post-label.gjs";

async function showModal(container, post) {
  let user;
  try {
    user = await AdminUser.find(post.user_id);
  } catch (error) {
    popupAjaxError(error);
    return;
  }

  container.lookup("service:modal").show(ShadowbanUserModal, {
    model: {
      user,
      onSuccess: () =>
        container.lookup("service:toasts").success({
          data: {
            message: i18n("shadowban.started", { username: user.username }),
          },
        }),
    },
  });
}

export default {
  name: "shadowban",

  initialize(container) {
    const currentUser = container.lookup("service:current-user");
    if (!currentUser?.staff) {
      return;
    }

    withPluginApi((api) => {
      api.addTrackedPostProperties("shadowbanned");
      api.renderAfterWrapperOutlet(
        "post-meta-data-poster-name-user-link",
        ShadowbanPostLabel
      );

      if (!currentUser.can_shadowban) {
        return;
      }

      api.renderInOutlet("admin-user-details", ShadowbanControls);

      api.addPostAdminMenuButton((post) => {
        if (!(post.user_id > 0) || post.admin || post.moderator) {
          return;
        }

        return {
          icon: "user-secret",
          label: "shadowban.shadowban_user",
          className: "shadowban-user",
          action: () => showModal(container, post),
        };
      });
    });
  },
};
