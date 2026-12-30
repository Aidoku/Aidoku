// Copy this module into an aidoku-rs 0.3 source. See ../manga-comments.md.
use aidoku::{
	Page, PageContent, Result,
	alloc::{String, Vec},
	error,
	serde::{Deserialize, Serialize},
};

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Query {
	pub manga_key: String,
	pub page: u32,
	pub parent_id: Option<String>,
}

#[derive(Serialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct Item {
	pub id: String,
	pub author: String,
	pub text: String,
	pub date: Option<String>,
	pub reply_count: u32,
	pub concealed: bool,
}

#[derive(Serialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct CommentPage {
	pub comments: Vec<Item>,
	pub has_more: bool,
	pub website: Option<String>,
}

// None means the caller should handle this as an ordinary page description.
pub fn handle(
	page: &Page,
	fetch: impl FnOnce(Query) -> Result<CommentPage>,
) -> Option<Result<String>> {
	let PageContent::Text(text) = &page.content else {
		return None;
	};
	let json = text.strip_prefix("aidoku.mangaComments.v1\n")?;
	Some(
		serde_json::from_str::<Query>(json)
			.map_err(|_| error!("Invalid comment request"))
			.and_then(fetch)
			.and_then(|result| {
				serde_json::to_string(&result).map_err(|_| error!("Could not encode comments"))
			}),
	)
}
